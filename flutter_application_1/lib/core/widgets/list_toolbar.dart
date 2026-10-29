import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/widgets/responsive_date_range_picker.dart';

/// One choice in a toolbar dropdown. `value == ''` means "All".
class ToolbarOption {
  const ToolbarOption(this.value, this.label);
  final String value;
  final String label;
}

/// A single-select dropdown filter (Status ▾, Payment ▾, Type ▾ …).
class ToolbarFilter {
  const ToolbarFilter({required this.key, required this.label, required this.options,
      this.icon});
  final String key;
  final String label;
  final List<ToolbarOption> options;   // without the "All" entry
  final IconData? icon;
}

/// Date ranges offered by the Date ▾ filter.
enum DatePreset { today, last7, last30, thisMonth, custom }

class DateFilterValue {
  const DateFilterValue(this.preset, this.start, this.end);
  final DatePreset preset;
  final DateTime start;   // inclusive
  final DateTime end;     // exclusive

  static DateFilterValue of(DatePreset p, {DateTimeRange? custom, DateTime? now}) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    return switch (p) {
      DatePreset.today     => DateFilterValue(p, today, today.add(const Duration(days: 1))),
      DatePreset.last7     => DateFilterValue(p, today.subtract(const Duration(days: 6)),
                                today.add(const Duration(days: 1))),
      DatePreset.last30    => DateFilterValue(p, today.subtract(const Duration(days: 29)),
                                today.add(const Duration(days: 1))),
      DatePreset.thisMonth => DateFilterValue(p, DateTime(n.year, n.month),
                                DateTime(n.year, n.month + 1)),
      DatePreset.custom    => DateFilterValue(p, custom!.start,
                                DateTime(custom.end.year, custom.end.month, custom.end.day + 1)),
    };
  }

  String get label {
    String d(DateTime x) => '${x.month}/${x.day}/${x.year % 100}';
    return switch (preset) {
      DatePreset.today     => 'Today',
      DatePreset.last7     => 'Last 7 days',
      DatePreset.last30    => 'Last 30 days',
      DatePreset.thisMonth => 'This month',
      DatePreset.custom    => '${d(start)} – ${d(end.subtract(const Duration(days: 1)))}',
    };
  }
}

/// Shared list toolbar: Search · Sort · filter dropdowns · Date · Clear all,
/// with the active filters shown as removable tags. Replaces the chip rows.
///
/// [counts], when given, is asked for per-option counts the moment a dropdown
/// opens ("Paid (12)") — usually count() aggregates on the current query.
class ListToolbar extends StatefulWidget {
  const ListToolbar({
    super.key,
    this.searchHint = 'Search',
    this.search = '',
    this.onSearch,
    this.sortOptions = const [],
    this.sort = '',
    this.onSort,
    this.filters = const [],
    this.values = const {},
    this.onFilter,
    this.showDate = false,
    this.date,
    this.onDate,
    this.dateLabel = 'Date',
    this.onClearAll,
    this.counts,
    this.extra = const [],
  });

  final String searchHint;
  final String search;
  final ValueChanged<String>? onSearch;
  final List<ToolbarOption> sortOptions;
  final String sort;
  final ValueChanged<String>? onSort;
  final List<ToolbarFilter> filters;
  final Map<String, String> values;
  final void Function(String key, String value)? onFilter;
  final bool showDate;
  final DateFilterValue? date;
  final ValueChanged<DateFilterValue?>? onDate;
  final String dateLabel;
  final VoidCallback? onClearAll;
  final Future<Map<String, int>> Function(String key)? counts;
  /// Extra controls (toggles such as "Group by customer").
  final List<Widget> extra;

  @override
  State<ListToolbar> createState() => _ListToolbarState();
}

class _ListToolbarState extends State<ListToolbar> {
  late final _searchCtrl = TextEditingController(text: widget.search);
  Timer? _debounce;
  String? _countingKey;

  @override
  void didUpdateWidget(ListToolbar old) {
    super.didUpdateWidget(old);
    if (widget.search != _searchCtrl.text && widget.search.isEmpty) _searchCtrl.clear();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool get _anyActive =>
      widget.search.isNotEmpty || widget.date != null ||
      widget.values.values.any((v) => v.isNotEmpty);

  Future<void> _openFilter(BuildContext btnContext, ToolbarFilter f) async {
    Map<String, int> counts = const {};
    if (widget.counts != null) {
      setState(() => _countingKey = f.key);
      try {
        counts = await widget.counts!(f.key).timeout(const Duration(seconds: 4));
      } catch (_) {
        counts = const {};
      }
      if (!mounted) return;
      setState(() => _countingKey = null);
    }
    if (!btnContext.mounted) return;
    final box = btnContext.findRenderObject() as RenderBox;
    final overlay = Overlay.of(btnContext).context.findRenderObject() as RenderBox;
    final pos = RelativeRect.fromRect(
      Rect.fromPoints(box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
          box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay)),
      Offset.zero & overlay.size,
    );
    String lbl(ToolbarOption o) =>
        counts.containsKey(o.value) ? '${o.label} (${counts[o.value]})' : o.label;
    final current = widget.values[f.key] ?? '';
    final picked = await showMenu<String>(
      context: btnContext,
      position: pos,
      color: AppColors.surface,
      items: [
        for (final o in [const ToolbarOption('', 'All'), ...f.options])
          PopupMenuItem<String>(
            value: o.value,
            height: 44,
            child: Row(children: [
              SizedBox(width: 20, child: current == o.value
                  ? Icon(Icons.check, size: 16, color: AppColors.accent) : null),
              const SizedBox(width: 6),
              Flexible(child: Text(lbl(o), style: TextStyle(fontSize: 13, color: AppColors.text))),
            ]),
          ),
      ],
    );
    if (picked != null) widget.onFilter?.call(f.key, picked);
  }

  Future<void> _openDate(BuildContext btnContext) async {
    final box = btnContext.findRenderObject() as RenderBox;
    final overlay = Overlay.of(btnContext).context.findRenderObject() as RenderBox;
    final pos = RelativeRect.fromRect(
      Rect.fromPoints(box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
          box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay)),
      Offset.zero & overlay.size,
    );
    const names = {
      DatePreset.today: 'Today', DatePreset.last7: 'Last 7 days',
      DatePreset.last30: 'Last 30 days', DatePreset.thisMonth: 'This month',
      DatePreset.custom: 'Custom range…',
    };
    final picked = await showMenu<Object>(
      context: btnContext,
      position: pos,
      color: AppColors.surface,
      items: [
        const PopupMenuItem<Object>(value: 'all', height: 44, child: Text('Any date')),
        for (final e in names.entries)
          PopupMenuItem<Object>(value: e.key, height: 44,
              child: Text(e.value, style: TextStyle(fontSize: 13, color: AppColors.text))),
      ],
    );
    if (picked == null) return;
    if (picked == 'all') return widget.onDate?.call(null);
    final p = picked as DatePreset;
    if (p == DatePreset.custom) {
      if (!mounted) return;
      final now = DateTime.now();
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: DateTime(now.year + 1),
        initialDateRange: widget.date == null ? null
            : DateTimeRange(start: widget.date!.start,
                end: widget.date!.end.subtract(const Duration(days: 1))),
        builder: (context, child) => ResponsiveDateRangePicker(child: child!),
      );
      if (range == null) return;
      widget.onDate?.call(DateFilterValue.of(DatePreset.custom, custom: range));
    } else {
      widget.onDate?.call(DateFilterValue.of(p));
    }
  }

  Widget _dropButton({required String label, String? value, required bool active,
      required void Function(BuildContext) onTap, bool busy = false, IconData? icon}) {
    return Builder(builder: (ctx) => SizedBox(
      height: 44,
      child: OutlinedButton(
        onPressed: () => onTap(ctx),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          foregroundColor: active ? AppColors.accent : AppColors.text2,
          backgroundColor: active ? AppColors.accent.withValues(alpha: 0.08) : null,
          side: BorderSide(color: active ? AppColors.accent : AppColors.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 15), const SizedBox(width: 6)],
          Text(value == null ? label : '$label: $value',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(width: 4),
          busy
              ? const SizedBox(width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.arrow_drop_down, size: 18),
        ]),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tags = <Widget>[];
    void tag(String text, VoidCallback onRemove) => tags.add(InputChip(
          label: Text(text, style: TextStyle(fontSize: 12, color: AppColors.text)),
          onDeleted: onRemove,
          deleteIconColor: AppColors.muted,
          backgroundColor: AppColors.surface2,
          side: BorderSide(color: AppColors.border),
          materialTapTargetSize: MaterialTapTargetSize.padded,
        ));
    if (widget.search.isNotEmpty) {
      tag('Search: "${widget.search}"', () {
        _searchCtrl.clear();
        widget.onSearch?.call('');
      });
    }
    for (final f in widget.filters) {
      final v = widget.values[f.key] ?? '';
      if (v.isEmpty) continue;
      final o = f.options.firstWhere((o) => o.value == v, orElse: () => ToolbarOption(v, v));
      tag('${f.label}: ${o.label}', () => widget.onFilter?.call(f.key, ''));
    }
    if (widget.date != null) {
      tag('${widget.dateLabel}: ${widget.date!.label}', () => widget.onDate?.call(null));
    }

    String? sortLabel;
    for (final o in widget.sortOptions) {
      if (o.value == widget.sort) sortLabel = o.label;
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (widget.onSearch != null)
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 400),
                      () => widget.onSearch?.call(v.trim()));
                },
                onSubmitted: (v) {
                  _debounce?.cancel();
                  widget.onSearch?.call(v.trim());
                },
                style: TextStyle(fontSize: 13, color: AppColors.text),
                decoration: InputDecoration(
                  hintText: widget.searchHint,
                  hintStyle: TextStyle(fontSize: 13, color: AppColors.muted),
                  prefixIcon: Icon(Icons.search, size: 18, color: AppColors.muted),
                  isDense: true,
                  filled: true,
                  fillColor: AppColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.border)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: AppColors.border)),
                ),
              ),
            ),
          ),
        if (widget.sortOptions.isNotEmpty)
          _dropButton(
            label: 'Sort', value: sortLabel, active: false, icon: Icons.sort,
            onTap: (ctx) async {
              final box = ctx.findRenderObject() as RenderBox;
              final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox;
              final picked = await showMenu<String>(
                context: ctx,
                color: AppColors.surface,
                position: RelativeRect.fromRect(
                  Rect.fromPoints(
                      box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
                      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay)),
                  Offset.zero & overlay.size),
                items: [
                  for (final o in widget.sortOptions)
                    PopupMenuItem(value: o.value, height: 44, child: Row(children: [
                      SizedBox(width: 20, child: o.value == widget.sort
                          ? Icon(Icons.check, size: 16, color: AppColors.accent) : null),
                      const SizedBox(width: 6),
                      Text(o.label, style: TextStyle(fontSize: 13, color: AppColors.text)),
                    ])),
                ],
              );
              if (picked != null) widget.onSort?.call(picked);
            },
          ),
        for (final f in widget.filters)
          _dropButton(
            label: f.label,
            icon: f.icon,
            active: (widget.values[f.key] ?? '').isNotEmpty,
            busy: _countingKey == f.key,
            onTap: (ctx) => _openFilter(ctx, f),
          ),
        if (widget.showDate)
          _dropButton(
            label: widget.dateLabel, icon: Icons.calendar_today_outlined,
            active: widget.date != null,
            onTap: _openDate,
          ),
        ...widget.extra,
        if (_anyActive && widget.onClearAll != null)
          SizedBox(
            height: 44,
            child: TextButton.icon(
              onPressed: () {
                _searchCtrl.clear();
                widget.onClearAll!();
              },
              icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
              label: const Text('Clear all'),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            ),
          ),
      ]),
      if (tags.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: tags),
      ],
    ]);
  }
}

/// Small helper text style for row second lines.
TextStyle toolbarMeta() => AppTextStyles.bodySmall.copyWith(color: AppColors.muted);
