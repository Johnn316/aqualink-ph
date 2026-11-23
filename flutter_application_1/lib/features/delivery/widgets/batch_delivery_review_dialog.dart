import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/delivery_finalization_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/features/delivery/delivery_batching.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

typedef LoadDeliveryReviewOrder = Future<OrderModel?> Function(String orderId);
typedef FindDuplicateGcashReference =
    Future<String?> Function(String reference, String excludeOrderId);
typedef SubmitDeliveryReviewAttempt =
    Future<DeliveryFinalizationResult> Function(
      DeliveryFinalizationAttempt attempt,
    );

Future<void> showBatchDeliveryReviewDialog({
  required BuildContext context,
  required List<OrderModel> orders,
  required Map<String, DeliveryBatchReview> reviews,
  required String role,
  required String staffRole,
  required String? Function() currentSessionId,
  required LoadDeliveryReviewOrder loadOrder,
  required SubmitDeliveryReviewAttempt submitPrepared,
  required FindDuplicateGcashReference findDuplicateGcashReference,
  required String Function() createRequestId,
  required ValueChanged<DeliveryBatchReview> onReviewSaved,
}) async {
  final size = MediaQuery.sizeOf(context);
  final isPhone = size.width < 600;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => SafeArea(
      child: Dialog(
        key: const Key('batch-delivery-review-route'),
        insetPadding: EdgeInsets.symmetric(
          horizontal: isPhone ? 8 : 24,
          vertical: isPhone ? 8 : 24,
        ),
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SizedBox(
          width: isPhone ? size.width - 16 : math.min(860, size.width - 48),
          height: isPhone
              ? size.height - 16
              : math.min(720, size.height * 0.88),
          child: BatchDeliveryReviewDialog(
            orders: orders,
            reviews: reviews,
            role: role,
            staffRole: staffRole,
            currentSessionId: currentSessionId,
            loadOrder: loadOrder,
            submitPrepared: submitPrepared,
            findDuplicateGcashReference: findDuplicateGcashReference,
            createRequestId: createRequestId,
            onReviewSaved: onReviewSaved,
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      ),
    ),
  );
}

class BatchDeliveryReviewDialog extends StatefulWidget {
  const BatchDeliveryReviewDialog({
    super.key,
    required this.orders,
    required this.reviews,
    required this.role,
    required this.staffRole,
    required this.currentSessionId,
    required this.loadOrder,
    required this.submitPrepared,
    required this.findDuplicateGcashReference,
    required this.createRequestId,
    required this.onReviewSaved,
    required this.onClose,
  });

  final List<OrderModel> orders;
  final Map<String, DeliveryBatchReview> reviews;
  final String role;
  final String staffRole;
  final String? Function() currentSessionId;
  final LoadDeliveryReviewOrder loadOrder;
  final SubmitDeliveryReviewAttempt submitPrepared;
  final FindDuplicateGcashReference findDuplicateGcashReference;
  final String Function() createRequestId;
  final ValueChanged<DeliveryBatchReview> onReviewSaved;
  final VoidCallback onClose;

  @override
  State<BatchDeliveryReviewDialog> createState() =>
      _BatchDeliveryReviewDialogState();
}

class _BatchDeliveryReviewDialogState extends State<BatchDeliveryReviewDialog> {
  late final Map<String, DeliveryBatchReview> _reviews;
  final DeliveryBatchFinalizationExecutor _executor =
      DeliveryBatchFinalizationExecutor();
  DeliveryBatchDeliveryResult? _lastResult;
  bool _processing = false;
  int _processed = 0;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    _reviews = {};
    for (final order in widget.orders) {
      final id = order.id;
      if (id == null || id.isEmpty) continue;
      final existing = widget.reviews[id];
      _reviews[id] =
          existing?.reconcile(
            order: order,
            role: widget.role,
            staffRole: widget.staffRole,
          ) ??
          DeliveryBatchReview.forOrder(
            order,
            requestId: widget.createRequestId(),
            role: widget.role,
            staffRole: widget.staffRole,
          );
    }
  }

  int get _readyCount => _reviews.values
      .where((review) => review.state == DeliveryReviewState.ready)
      .length;
  int get _blockedCount => _reviews.values
      .where((review) => review.state == DeliveryReviewState.blocked)
      .length;
  int get _needsReviewCount => _reviews.values
      .where(
        (review) =>
            review.state == DeliveryReviewState.needsReview ||
            review.state == DeliveryReviewState.reviewable,
      )
      .length;
  int get _deliveredCount => _reviews.values
      .where((review) => review.state == DeliveryReviewState.finalized)
      .length;
  int get _failedCount => _reviews.values
      .where((review) => review.state == DeliveryReviewState.failed)
      .length;
  int get _ambiguousCount => _reviews.values
      .where((review) => review.state == DeliveryReviewState.ambiguous)
      .length;

  @override
  Widget build(BuildContext context) {
    final allowed = DeliveryBatchPolicy.canReviewDelivery(
      widget.role,
      widget.staffRole,
    );
    return Column(
      key: const Key('batch-delivery-review-dialog'),
      children: [
        _header(),
        const Divider(height: 1),
        if (!allowed)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Admin, Staff (all), or Rider access is required.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.danger),
                ),
              ),
            ),
          )
        else
          Expanded(
            child: Scrollbar(
              child: ListView(
                key: const Key('batch-delivery-review-scroll'),
                padding: const EdgeInsets.all(16),
                children: [
                  _counts(),
                  if (_processing) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      key: const Key('batch-delivery-progress'),
                      value: _total == 0 ? null : _processed / _total,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Processing $_processed/$_total sequentially',
                      style: AppTextStyles.micro.copyWith(
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                  if (_lastResult != null) ...[
                    const SizedBox(height: 12),
                    _resultSummary(_lastResult!),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Review every customer separately. Only Ready orders are delivered, one trusted request at a time.',
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final order in widget.orders) _orderCard(order),
                ],
              ),
            ),
          ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: _processing ? null : widget.onClose,
                child: const Text('Close'),
              ),
              if (allowed && _failedCount + _ambiguousCount > 0)
                OutlinedButton.icon(
                  key: const Key('retry-batch-delivery'),
                  onPressed: _processing
                      ? null
                      : () => _execute(retryOnly: true),
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('Retry Failed / Ambiguous'),
                ),
              if (allowed)
                ElevatedButton.icon(
                  key: const Key('deliver-ready-orders'),
                  onPressed: _processing || _readyCount == 0
                      ? null
                      : () => _execute(retryOnly: false),
                  icon: _processing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.local_shipping_outlined, size: 17),
                  label: Text(
                    _processing ? 'Delivering...' : 'Deliver Ready Orders',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
    child: Row(
      children: [
        Icon(Icons.fact_check_outlined, color: AppColors.accent),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Review Batch Delivery', style: AppTextStyles.cardTitle),
              Text(
                'Trusted per-customer finalization',
                style: AppTextStyles.micro.copyWith(color: AppColors.accent2),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close delivery review',
          onPressed: _processing ? null : widget.onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _counts() => Wrap(
    key: const Key('batch-review-counts'),
    spacing: 8,
    runSpacing: 8,
    children: [
      _countChip('Selected', widget.orders.length, AppColors.accent),
      _countChip('Ready', _readyCount, AppColors.accent2),
      _countChip('Needs Review', _needsReviewCount, AppColors.warn),
      _countChip('Blocked', _blockedCount, AppColors.danger),
      if (_deliveredCount > 0)
        _countChip('Delivered', _deliveredCount, AppColors.accent2),
      if (_failedCount > 0)
        _countChip('Failed', _failedCount, AppColors.danger),
      if (_ambiguousCount > 0)
        _countChip('Ambiguous', _ambiguousCount, AppColors.warn),
    ],
  );

  Widget _countChip(String label, int count, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      '$label $count',
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
    ),
  );

  Widget _resultSummary(DeliveryBatchDeliveryResult result) {
    final issueLines = <String>[
      for (final entry in result.needsReview.entries)
        '${_displayId(entry.key)}: ${entry.value}',
      for (final id in result.ambiguous)
        '${_displayId(id)}: outcome unknown; retry only with the same request',
      for (final entry in result.failed.entries)
        '${_displayId(entry.key)}: ${friendlyError(entry.value)}',
      for (final entry in result.skipped.entries)
        '${_displayId(entry.key)}: ${entry.value}',
    ];
    return Container(
      key: const Key('batch-delivery-result-summary'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (result.fullySuccessful ? AppColors.accent2 : AppColors.warn)
            .withValues(alpha: 0.1),
        border: Border.all(
          color: (result.fullySuccessful ? AppColors.accent2 : AppColors.warn)
              .withValues(alpha: 0.35),
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${result.delivered.length} delivered · '
            '${result.failed.length} failed · '
            '${result.ambiguous.length} ambiguous · '
            '${result.needsReview.length} needs review · '
            '${result.skipped.length} skipped',
            style: AppTextStyles.labelMd,
          ),
          if (issueLines.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final line in issueLines)
              Text(
                '• $line',
                style: AppTextStyles.micro.copyWith(color: AppColors.text2),
              ),
          ],
        ],
      ),
    );
  }

  String _displayId(String orderId) =>
      widget.orders
          .where((order) => order.id == orderId)
          .map((order) => order.displayId)
          .firstOrNull ??
      orderId;

  Future<void> _execute({required bool retryOnly}) async {
    if (_processing || _executor.running) return;
    final candidates = _reviews.values
        .where(
          (review) => retryOnly
              ? review.state == DeliveryReviewState.failed ||
                    review.state == DeliveryReviewState.ambiguous
              : review.state == DeliveryReviewState.ready,
        )
        .toList(growable: false);
    if (candidates.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          retryOnly ? 'Retry delivery requests?' : 'Deliver ready orders?',
        ),
        content: Text(
          retryOnly
              ? 'Retry ${candidates.length} failed or uncertain request${candidates.length == 1 ? '' : 's'} sequentially. Uncertain attempts keep their original request and payment payload.'
              : 'Finalize ${candidates.length} individually reviewed order${candidates.length == 1 ? '' : 's'} sequentially. Each customer handoff and payment decision remains separate.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(retryOnly ? 'Retry Requests' : 'Deliver Orders'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _processing = true;
      _processed = 0;
      _total = candidates.length;
      _lastResult = null;
    });
    final result = await _executor.run(
      reviews: candidates,
      role: widget.role,
      staffRole: widget.staffRole,
      currentSessionId: widget.currentSessionId,
      loadOrder: widget.loadOrder,
      submitPrepared: widget.submitPrepared,
      retryOnly: retryOnly,
      onReviewChanged: (review) {
        if (!mounted) return;
        _reviews[review.orderId] = review;
        widget.onReviewSaved(review);
        setState(() {});
      },
      onProgress: (processed, total) {
        if (!mounted) return;
        setState(() {
          _processed = processed;
          _total = total;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _processing = false;
      _lastResult = result;
    });
  }

  Widget _orderCard(OrderModel order) {
    final id = order.id ?? '';
    final review =
        _reviews[id] ??
        DeliveryBatchReview.forOrder(
          order,
          requestId: widget.createRequestId(),
          role: widget.role,
          staffRole: widget.staffRole,
        );
    final (label, color) = _statePresentation(review.state);
    final canOpen =
        !_processing &&
        review.state != DeliveryReviewState.blocked &&
        review.state != DeliveryReviewState.ambiguous &&
        review.state != DeliveryReviewState.finalized;
    final actionLabel = review.attempt == null
        ? 'Review Delivery'
        : review.state == DeliveryReviewState.ready
        ? 'Start New Review'
        : 'Review Again';
    return Container(
      key: Key('batch-review-order-$id'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelMd,
                    ),
                    Text(
                      '${order.displayId} · ${order.orderCategory} · ${order.quantity} gallon${order.quantity == 1 ? '' : 's'}',
                      style: AppTextStyles.micro.copyWith(
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusChip(label, color),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 5,
            children: [
              _metric('Total', order.amount),
              _metric('Paid', order.amountPaid),
              _metric('Balance', order.balanceDue),
              Text(
                '${order.paymentMethod} · ${order.paymentStatus}',
                style: AppTextStyles.micro.copyWith(color: AppColors.text2),
              ),
            ],
          ),
          if (review.message != null) ...[
            const SizedBox(height: 8),
            Text(
              review.message!,
              style: AppTextStyles.micro.copyWith(color: color),
            ),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              key: Key('batch-review-button-$id'),
              onPressed: canOpen ? () => _openReview(order, review) : null,
              icon: const Icon(Icons.person_outline, size: 17),
              label: Text(
                review.state == DeliveryReviewState.ambiguous
                    ? 'Reconciliation Required'
                    : actionLabel,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, double value) => Text(
    '$label ₱${value.toStringAsFixed(2)}',
    style: AppTextStyles.micro.copyWith(color: AppColors.text2),
  );

  Widget _statusChip(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );

  (String, Color) _statePresentation(DeliveryReviewState state) =>
      switch (state) {
        DeliveryReviewState.ready => ('Ready', AppColors.accent2),
        DeliveryReviewState.blocked => ('Blocked', AppColors.danger),
        DeliveryReviewState.finalized => ('Finalized', AppColors.accent2),
        DeliveryReviewState.failed => ('Failed', AppColors.danger),
        DeliveryReviewState.ambiguous => ('Ambiguous', AppColors.warn),
        DeliveryReviewState.needsReview => ('Needs Review', AppColors.warn),
        DeliveryReviewState.reviewable => ('Reviewable', AppColors.accent),
      };

  Future<void> _openReview(
    OrderModel displayedOrder,
    DeliveryBatchReview review,
  ) async {
    var base = review;
    if (review.attempt != null) {
      final restart = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Start a new review?'),
          content: const Text(
            'The prepared review is immutable. Starting again creates a new request and requires a new handoff confirmation.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep Review'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Start New Review'),
            ),
          ],
        ),
      );
      if (restart != true || !mounted) return;
      final live = await widget.loadOrder(displayedOrder.id!);
      if (!mounted) return;
      if (live == null) {
        _showError('This order is no longer available.');
        return;
      }
      base = DeliveryBatchReview.forOrder(
        live,
        requestId: widget.createRequestId(),
        role: widget.role,
        staffRole: widget.staffRole,
      );
    }

    final saved = await showDialog<DeliveryBatchReview>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DeliveryReviewEditor(
        order: displayedOrder,
        baseReview: base,
        role: widget.role,
        staffRole: widget.staffRole,
        currentSessionId: widget.currentSessionId,
        loadOrder: widget.loadOrder,
        findDuplicateGcashReference: widget.findDuplicateGcashReference,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() => _reviews[saved.orderId] = saved);
    widget.onReviewSaved(saved);
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.danger),
    );
  }
}

class _DeliveryReviewEditor extends StatefulWidget {
  const _DeliveryReviewEditor({
    required this.order,
    required this.baseReview,
    required this.role,
    required this.staffRole,
    required this.currentSessionId,
    required this.loadOrder,
    required this.findDuplicateGcashReference,
  });

  final OrderModel order;
  final DeliveryBatchReview baseReview;
  final String role;
  final String staffRole;
  final String? Function() currentSessionId;
  final LoadDeliveryReviewOrder loadOrder;
  final FindDuplicateGcashReference findDuplicateGcashReference;

  @override
  State<_DeliveryReviewEditor> createState() => _DeliveryReviewEditorState();
}

class _DeliveryReviewEditorState extends State<_DeliveryReviewEditor> {
  final _gcashController = TextEditingController();
  bool _handoffConfirmed = false;
  bool _duplicateAcknowledged = false;
  bool _working = false;
  String? _duplicateOrderId;
  String? _error;
  DeliveryPaymentDecision? _decision;

  bool get _isPaid => widget.order.paymentStatus == 'Paid';
  bool get _isGcash => widget.order.paymentMethod == 'GCash';
  bool get _overpaymentBlocked =>
      widget.order.overpaid && widget.order.overpaymentStatus != 'Change given';

  @override
  void initState() {
    super.initState();
    if (_isPaid) _decision = DeliveryPaymentDecision.alreadyPaid;
  }

  @override
  void dispose() {
    _gcashController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isPhone = size.width < 600;
    return SafeArea(
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: isPhone ? 8 : 24,
          vertical: isPhone ? 8 : 24,
        ),
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: size.height * (isPhone ? 0.96 : 0.88),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Review ${widget.order.displayId}',
                        style: AppTextStyles.cardTitle,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cancel review',
                      onPressed: _working ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    18,
                    16,
                    18,
                    18 + MediaQuery.viewInsetsOf(context).bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.order.customerName,
                        style: AppTextStyles.labelMd,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${widget.order.orderCategory} · ${widget.order.quantity} gallon${widget.order.quantity == 1 ? '' : 's'} · Total ₱${widget.order.amount.toStringAsFixed(2)}',
                        style: AppTextStyles.bodySmall,
                      ),
                      Text(
                        'Paid ₱${widget.order.amountPaid.toStringAsFixed(2)} · Balance ₱${widget.order.balanceDue.toStringAsFixed(2)}',
                        style: AppTextStyles.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      CheckboxListTile(
                        key: const Key('batch-review-handoff'),
                        value: _handoffConfirmed,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'I confirm that I handed this order to the customer.',
                        ),
                        onChanged: _working
                            ? null
                            : (value) => setState(
                                () => _handoffConfirmed = value ?? false,
                              ),
                      ),
                      const SizedBox(height: 8),
                      Text('Payment review', style: AppTextStyles.labelMd),
                      const SizedBox(height: 6),
                      if (_isPaid)
                        _notice('Already Paid', AppColors.accent2)
                      else ...[
                        RadioGroup<DeliveryPaymentDecision>(
                          groupValue: _decision,
                          onChanged: _working
                              ? (_) {}
                              : (value) => setState(() {
                                  _decision = value;
                                  _error = null;
                                }),
                          child: Column(
                            children: [
                              RadioListTile<DeliveryPaymentDecision>(
                                key: const Key('batch-review-collect-payment'),
                                value: DeliveryPaymentDecision.collectRemaining,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  _isGcash
                                      ? 'GCash collected'
                                      : 'Cash collected',
                                ),
                                subtitle: Text(
                                  'Collect remaining ₱${widget.order.balanceDue.toStringAsFixed(2)}',
                                ),
                              ),
                              const RadioListTile<DeliveryPaymentDecision>(
                                key: Key('batch-review-keep-pending'),
                                value: DeliveryPaymentDecision.keepPending,
                                contentPadding: EdgeInsets.zero,
                                title: Text('Keep Payment Pending'),
                                subtitle: Text(
                                  'Deliver without collecting the remaining balance.',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (!_isPaid &&
                          _isGcash &&
                          _decision ==
                              DeliveryPaymentDecision.collectRemaining) ...[
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('batch-review-gcash-reference'),
                          controller: _gcashController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          maxLength: 13,
                          decoration: const InputDecoration(
                            labelText: 'GCash reference number',
                            hintText: '10–13 digits',
                            counterText: '',
                          ),
                          onChanged: (_) => setState(() {
                            _duplicateOrderId = null;
                            _duplicateAcknowledged = false;
                            _error = null;
                          }),
                        ),
                      ],
                      if (_duplicateOrderId != null) ...[
                        const SizedBox(height: 8),
                        _notice(
                          'Reference already used on $_duplicateOrderId.',
                          AppColors.warn,
                        ),
                        CheckboxListTile(
                          key: const Key('batch-review-duplicate-ack'),
                          value: _duplicateAcknowledged,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'I reviewed this duplicate and want to continue.',
                          ),
                          onChanged: _working
                              ? null
                              : (value) => setState(
                                  () => _duplicateAcknowledged = value ?? false,
                                ),
                        ),
                      ],
                      if (_overpaymentBlocked) ...[
                        const SizedBox(height: 10),
                        _notice(
                          'Resolve the overpayment and confirm change given before saving.',
                          AppColors.danger,
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          key: const Key('batch-review-error'),
                          style: TextStyle(
                            color: AppColors.danger,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _working ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      key: const Key('batch-review-save'),
                      onPressed: _working || _overpaymentBlocked ? null : _save,
                      icon: _working
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.save_outlined, size: 17),
                      label: const Text('Save Review'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _notice(String text, Color color) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(text, style: TextStyle(color: color, fontSize: 12)),
  );

  Future<void> _save() async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (_isGcash &&
          _decision == DeliveryPaymentDecision.collectRemaining &&
          RegExp(r'^\d{10,13}$').hasMatch(_gcashController.text.trim())) {
        final duplicate = await widget.findDuplicateGcashReference(
          _gcashController.text.trim(),
          widget.order.id!,
        );
        if (!mounted) return;
        if (duplicate != null && !_duplicateAcknowledged) {
          setState(() {
            _working = false;
            _duplicateOrderId = duplicate;
            _error = 'Review and acknowledge the duplicate reference.';
          });
          return;
        }
      }
      final live = await widget.loadOrder(widget.order.id!);
      if (!mounted) return;
      if (live == null) {
        setState(() {
          _working = false;
          _error = 'This order is no longer available.';
        });
        return;
      }
      final fresh = DeliveryBatchReview.forOrder(
        live,
        requestId: widget.baseReview.requestId,
        role: widget.role,
        staffRole: widget.staffRole,
      );
      final saved = fresh.prepare(
        order: live,
        role: widget.role,
        staffRole: widget.staffRole,
        sessionId: widget.currentSessionId(),
        handoffConfirmed: _handoffConfirmed,
        paymentDecision: _decision,
        paymentMethod: live.paymentMethod == 'COD'
            ? 'Cash'
            : live.paymentMethod,
        gcashRefNumber: _gcashController.text.trim().isEmpty
            ? null
            : _gcashController.text.trim(),
        duplicateGcashAcknowledged: _duplicateAcknowledged,
      );
      if (saved.state != DeliveryReviewState.ready) {
        setState(() {
          _working = false;
          _error = saved.message ?? 'Review is incomplete.';
        });
        return;
      }
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = friendlyError(error);
      });
    }
  }
}
