import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/expenses/models/expense_model.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  final _amountCtrl = TextEditingController();
  final _descCtrl   = TextEditingController();

  String   _category     = kExpenseCategories.first;
  DateTime _selectedDate = DateTime.now();
  bool     _saving       = false;
  String?  _error;
  late final Stream<QuerySnapshot> _expensesStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _expensesStream = FirestoreService.streamExpenses();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _amountCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 2),
    );
    if (picked != null && mounted) setState(() => _selectedDate = picked);
  }

  Future<void> _submit() async {
    setState(() => _error = null);

    final amtStr = _amountCtrl.text.trim();
    if (amtStr.isEmpty) {
      setState(() => _error = 'Amount is required.');
      return;
    }
    final amt = double.tryParse(amtStr);
    if (amt == null) {
      setState(() => _error = 'Enter a valid number for amount.');
      return;
    }
    if (amt <= 0) {
      setState(() => _error = 'Amount must be greater than zero.');
      return;
    }

    setState(() => _saving = true);
    try {
      final uid = AuthService.currentUser?.uid ?? '';
      await FirestoreService.addExpense(ExpenseModel(
        amount:      amt,
        category:    _category,
        description: _descCtrl.text.trim(),
        date:        _selectedDate,
        createdBy:   uid,
      ).toMap());
      if (mounted) {
        setState(() {
          _amountCtrl.clear();
          _descCtrl.clear();
          _category     = kExpenseCategories.first;
          _selectedDate = DateTime.now();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Failed to save: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete(BuildContext context, ExpenseModel e) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Delete Expense?',
            style: TextStyle(color: AppColors.text, fontSize: 16,
                fontWeight: FontWeight.w700)),
        content: Text(
          'Delete ₱${e.amount.toStringAsFixed(2)} — ${e.category}?\nThis cannot be undone.',
          style: TextStyle(color: AppColors.text2, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
                elevation: 0),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && e.id != null) {
      await FirestoreService.deleteExpense(e.id!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Expense Tracking', style: AppTextStyles.pageTitle),
          const SizedBox(height: 4),
          Text('Record business expenses to calculate accurate net profit.',
              style: TextStyle(fontSize: 12, color: AppColors.muted)),
          const SizedBox(height: 20),

          LayoutBuilder(builder: (_, constraints) {
            final isWide = constraints.maxWidth >= 768;
            if (isWide) {
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 320, child: _addForm()),
                const SizedBox(width: 20),
                Expanded(child: _expenseList()),
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _addForm(),
              const SizedBox(height: 20),
              _expenseList(),
            ]);
          }),
        ]),
      ),
    );
  }

  // ── Add Form ────────────────────────────────────────────────────────────────

  Widget _addForm() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Add Expense', style: TextStyle(
            fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
        const SizedBox(height: 16),

        // Amount
        _formLabel('Amount (₱) *'),
        const SizedBox(height: 4),
        TextField(
          controller: _amountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
          ],
          style: TextStyle(fontSize: 13, color: AppColors.text),
          decoration: _inputDeco('e.g. 500.00'),
          onChanged: (_) { if (_error != null) setState(() => _error = null); },
        ),
        const SizedBox(height: 12),

        // Category
        _formLabel('Category'),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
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
                DropdownMenuItem(value: c, child: Text(c))).toList(),
            onChanged: (v) { if (v != null) setState(() => _category = v); },
          ),
        ),
        const SizedBox(height: 12),

        // Description
        _formLabel('Description (optional)'),
        const SizedBox(height: 4),
        TextField(
          controller: _descCtrl,
          style: TextStyle(fontSize: 13, color: AppColors.text),
          maxLines: 2,
          decoration: _inputDeco('e.g. Monthly electricity bill'),
        ),
        const SizedBox(height: 12),

        // Date picker
        _formLabel('Date'),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: _pickDate,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(children: [
              Icon(Icons.calendar_today_outlined, size: 14, color: AppColors.muted),
              const SizedBox(width: 8),
              Text(_fmtDate(_selectedDate),
                  style: TextStyle(fontSize: 13, color: AppColors.text)),
              const Spacer(),
              Text('Change',
                  style: TextStyle(fontSize: 11, color: AppColors.accent)),
            ]),
          ),
        ),
        const SizedBox(height: 4),
        Text('Tap to change — defaults to today.',
            style: TextStyle(fontSize: 10, color: AppColors.muted)),

        // Inline error
        if (_error != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.1),
              border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(_error!,
                style: TextStyle(fontSize: 12, color: AppColors.danger)),
          ),
        ],
        const SizedBox(height: 16),

        // Submit
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _saving ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.5),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: _saving
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Add Expense',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ),
      ]),
    );
  }

  // ── Expense List ────────────────────────────────────────────────────────────

  Widget _expenseList() {
    return StreamBuilder<QuerySnapshot>(
      stream: _expensesStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _listError();
        }

        final expenses = (snapshot.data?.docs ?? [])
            .map((d) => ExpenseModel.fromMap(
                d.id, d.data() as Map<String, dynamic>))
            .toList();

        final now = DateTime.now();
        final thisMonth = expenses
            .where((e) => e.date.year == now.year && e.date.month == now.month)
            .toList();
        final monthTotal = thisMonth.fold(0.0, (s, e) => s + e.amount);

        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // This-month summary
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.trending_down_rounded,
                    size: 18, color: AppColors.danger),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('TOTAL EXPENSES THIS MONTH',
                    style: TextStyle(fontSize: 10, color: AppColors.muted,
                        letterSpacing: 0.5)),
                const SizedBox(height: 2),
                Text('₱${_fmtAmt(monthTotal)}',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
                        color: AppColors.danger, fontFeatures: const [FontFeature('tnum')])),
              ])),
              Text('${thisMonth.length} record${thisMonth.length == 1 ? '' : 's'}',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ]),
          ),
          const SizedBox(height: 12),

          Text('All Expenses', style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text)),
          const SizedBox(height: 8),

          if (snapshot.connectionState == ConnectionState.waiting)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (expenses.isEmpty)
            _emptyState()
          else
            ...expenses.map((e) => _expenseRow(context, e)),
        ]);
      },
    );
  }

  Widget _expenseRow(BuildContext context, ExpenseModel e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.1),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(e.category,
              style: TextStyle(fontSize: 10, color: AppColors.accent,
                  fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (e.description.isNotEmpty)
            Text(e.description,
                style: TextStyle(fontSize: 12, color: AppColors.text,
                    fontWeight: FontWeight.w500),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(_fmtDate(e.date),
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ])),
        const SizedBox(width: 10),
        Text('₱${_fmtAmt(e.amount)}',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                color: AppColors.text, fontFeatures: const [FontFeature('tnum')])),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: () => _confirmDelete(context, e),
          child: Container(
            width: 28, height: 28,
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.08),
              border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Icon(Icons.delete_outline, size: 14, color: AppColors.danger),
          ),
        ),
      ]),
    );
  }

  Widget _listError() => Container(
    padding: const EdgeInsets.symmetric(vertical: 40),
    alignment: Alignment.center,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_off_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.5)),
      const SizedBox(height: 12),
      Text('Could not load expenses.',
          style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _emptyState() => Container(
    padding: const EdgeInsets.symmetric(vertical: 40),
    alignment: Alignment.center,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.receipt_long_outlined, size: 48,
          color: AppColors.muted.withValues(alpha: 0.4)),
      const SizedBox(height: 12),
      Text('No expenses recorded yet.',
          style: TextStyle(color: AppColors.muted, fontSize: 13)),
      const SizedBox(height: 4),
      Text('Use the form to add your first business expense.',
          style: TextStyle(color: AppColors.muted, fontSize: 11)),
    ]),
  );

  // ── Helpers ─────────────────────────────────────────────────────────────────

  Widget _formLabel(String text) => Text(text,
      style: TextStyle(fontSize: 11, color: AppColors.text2,
          fontWeight: FontWeight.w500));

  InputDecoration _inputDeco(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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

  String _fmtDate(DateTime dt) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  String _fmtAmt(double v) {
    final parts = v.toStringAsFixed(2).split('.');
    final intPart = parts[0];
    final buf = StringBuffer();
    for (int i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(',');
      buf.write(intPart[i]);
    }
    return '$buf.${parts[1]}';
  }
}
