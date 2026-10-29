import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/customer/customer_portal_state.dart';

class CustomerGallonChoice {
  const CustomerGallonChoice({
    required this.id,
    required this.code,
    required this.status,
    required this.fillCount,
    required this.price,
    this.busyLabel,
  });

  final String id;
  final String code;
  final String status;
  final int fillCount;
  final double price;
  final String? busyLabel;

  bool get isBusy => busyLabel != null;
}

class CustomerGallonPicker extends StatefulWidget {
  const CustomerGallonPicker({
    super.key,
    required this.choices,
    required this.initialSelection,
    required this.onCancel,
    required this.onConfirm,
  });

  final ValueListenable<List<CustomerGallonChoice>> choices;
  final Set<String> initialSelection;
  final VoidCallback onCancel;
  final ValueChanged<Set<String>> onConfirm;

  @override
  State<CustomerGallonPicker> createState() => _CustomerGallonPickerState();
}

class _CustomerGallonPickerState extends State<CustomerGallonPicker> {
  late Set<String> _draft;
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _draft = Set<String>.of(widget.initialSelection);
    widget.choices.addListener(_reconcileAvailability);
    _reconcileAvailability();
  }

  @override
  void didUpdateWidget(covariant CustomerGallonPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.choices != widget.choices) {
      oldWidget.choices.removeListener(_reconcileAvailability);
      widget.choices.addListener(_reconcileAvailability);
      _reconcileAvailability();
    }
  }

  @override
  void dispose() {
    widget.choices.removeListener(_reconcileAvailability);
    super.dispose();
  }

  List<CustomerGallonChoice> get _choices => widget.choices.value;

  List<String> get _eligibleIds => [
    for (final choice in _choices)
      if (!choice.isBusy) choice.id,
  ];

  void _reconcileAvailability() {
    final next = CustomerGallonPagination.reconcileSelection(
      selectedIds: _draft,
      eligibleIds: _eligibleIds,
    );
    final nextPage = CustomerGallonPagination.clampPageIndex(
      pageIndex: _pageIndex,
      itemCount: _choices.length,
    );
    if (!mounted) {
      _draft = next;
      _pageIndex = nextPage;
      return;
    }
    setState(() {
      _draft = next;
      _pageIndex = nextPage;
    });
  }

  void _toggle(CustomerGallonChoice choice) {
    if (choice.isBusy) return;
    setState(() {
      _draft = CustomerGallonPagination.toggleSelection(
        selectedIds: _draft,
        gallonId: choice.id,
        eligibleIds: _eligibleIds,
      );
    });
  }

  void _toggleAll() {
    setState(() {
      _draft = CustomerGallonPagination.selectAcrossAllPages(
        selectedIds: _draft,
        eligibleIds: _eligibleIds,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bodySmall = theme.textTheme.bodySmall;
    final labelSmall = theme.textTheme.labelSmall;
    final choices = _choices;
    final pageChoices = CustomerGallonPagination.pageItems(choices, _pageIndex);
    final pages = CustomerGallonPagination.totalPagesFor(choices.length);
    final selectable = _eligibleIds.take(CustomerGallonPagination.maxSelection);
    final allSelected =
        selectable.isNotEmpty && selectable.every(_draft.contains);
    final subtotal = pageChoices.isEmpty
        ? 0.0
        : _draft.length * pageChoices.first.price;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Choose Gallons', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        '${_draft.length} selected · Maximum ${CustomerGallonPagination.maxSelection}',
                        style: bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Cancel',
                  onPressed: widget.onCancel,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.outlineVariant),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Select All applies across all pages and skips Busy gallons.',
                    style: labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: _eligibleIds.isEmpty ? null : _toggleAll,
                  child: Text(allSelected ? 'Deselect All' : 'Select All'),
                ),
              ],
            ),
          ),
          Expanded(
            child: choices.isEmpty
                ? Center(child: Text('No gallons available.', style: bodySmall))
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: pageChoices.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final choice = pageChoices[index];
                      final selected = _draft.contains(choice.id);
                      return Opacity(
                        opacity: choice.isBusy ? 0.55 : 1,
                        child: Material(
                          color: selected
                              ? colors.secondary.withValues(alpha: 0.08)
                              : colors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: selected
                                  ? colors.secondary
                                  : colors.outlineVariant,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: choice.isBusy ? null : () => _toggle(choice),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: selected,
                                    onChanged: choice.isBusy
                                        ? null
                                        : (_) => _toggle(choice),
                                    activeColor: colors.secondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          choice.code,
                                          style: bodySmall?.copyWith(
                                            color: colors.onSurface,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          'Status: ${choice.status} · Fills: ${choice.fillCount}',
                                          style: labelSmall,
                                        ),
                                        if (choice.busyLabel != null)
                                          Text(
                                            choice.busyLabel!,
                                            style: labelSmall?.copyWith(
                                              color: colors.tertiary,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '₱${choice.price.toStringAsFixed(0)}',
                                        style: bodySmall?.copyWith(
                                          color: colors.secondary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if (choice.isBusy)
                                        Text(
                                          'Busy',
                                          style: labelSmall?.copyWith(
                                            color: colors.tertiary,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (CustomerGallonPagination.shouldShowControls(choices.length))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final previous = OutlinedButton.icon(
                    onPressed: _pageIndex == 0
                        ? null
                        : () => setState(() => _pageIndex--),
                    icon: const Icon(Icons.chevron_left),
                    label: const Text('Previous'),
                  );
                  final indicator = Text(
                    'Page ${_pageIndex + 1} of $pages',
                    textAlign: TextAlign.center,
                    style: bodySmall?.copyWith(fontWeight: FontWeight.w600),
                  );
                  final next = OutlinedButton.icon(
                    onPressed: _pageIndex >= pages - 1
                        ? null
                        : () => setState(() => _pageIndex++),
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.chevron_right),
                    label: const Text('Next'),
                  );
                  if (CustomerGallonPagination.controlsLayoutForViewport(
                        constraints.maxWidth,
                      ) ==
                      CustomerGallonPaginationLayout.stacked) {
                    return Column(
                      children: [
                        indicator,
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(child: previous),
                            const SizedBox(width: 10),
                            Expanded(child: next),
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      previous,
                      Expanded(child: indicator),
                      next,
                    ],
                  );
                },
              ),
            ),
          Divider(height: 1, color: colors.outlineVariant),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_draft.length} gallon${_draft.length == 1 ? '' : 's'} selected',
                        style: bodySmall,
                      ),
                    ),
                    Text(
                      'Subtotal ₱${subtotal.toStringAsFixed(0)}',
                      style: bodySmall?.copyWith(
                        color: colors.secondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final cancel = OutlinedButton(
                      onPressed: widget.onCancel,
                      child: const Text('Cancel'),
                    );
                    final confirm = ElevatedButton(
                      onPressed: () => widget.onConfirm(Set<String>.of(_draft)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colors.secondary,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Confirm Selection'),
                    );
                    if (constraints.maxWidth < 320) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [confirm, const SizedBox(height: 8), cancel],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: cancel),
                        const SizedBox(width: 10),
                        Expanded(child: confirm),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
