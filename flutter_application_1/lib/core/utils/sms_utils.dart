import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/branding_service.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

// Status values that have SMS templates (mirrors resolveStatusKey in sms.ts).
const _smsStatusKeys = <String, String>{
  'Confirmed':             'confirmed',
  'On the Way to Pick Up': 'onTheWayToPickUp',
  'Ready for Pickup':      'readyForPickup',
  'Delivered':             'delivered',
  'Picked Up':             'delivered',
  // 'In Transit' is category-aware — handled separately below.
};

// Mirrors FALLBACK_TEMPLATES in sms.ts — keep in sync.
// Not a const so BrandingService.stationName is read at call time.
Map<String, String> get _smsFallbacks {
  final s = BrandingService.stationName;
  return {
    'confirmed':
      "$s: Order {{orderId}} confirmed. We'll update you on your delivery. -AquaLink PH",
    'onTheWayToPickUp':
      '$s: Our rider is on the way to pick up your gallons for {{orderId}}.',
    'inTransit':
      '$s: Order {{orderId}} is out for delivery. Please prepare P{{amount}} if paying cash.',
    'inTransitRefill':
      '$s: Order {{orderId}} is out for delivery. Please prepare P{{amount}} if paying cash.',
    'readyForPickup':
      '$s: Order {{orderId}} is ready for pickup at the station.',
    'delivered':
      '$s: Order {{orderId}} completed. Thank you!',
  };
}

/// Builds the SMS preview text that the Cloud Function would send for this
/// order's current status. Returns null if the status has no template.
String? buildSmsPreview(OrderModel o, Map<String, dynamic> smsConfig) {
  if (o.id == null) return null;

  String? statusKey;
  if (o.status == 'In Transit') {
    statusKey = o.isRefill ? 'inTransitRefill' : 'inTransit';
  } else {
    statusKey = _smsStatusKeys[o.status];
  }
  if (statusKey == null) return null;

  final templates = smsConfig['templates'] as Map<String, dynamic>? ?? {};
  final template  = (templates[statusKey] as String?) ?? _smsFallbacks[statusKey] ?? '';
  if (template.isEmpty) return null;

  final displayId = 'ORD-${o.id!.substring(0, 6).toUpperCase()}';
  final amountStr = o.amount.toStringAsFixed(0);

  final senderRaw       = (smsConfig['senderId'] as String?) ?? 'Unisoft';
  final senderLower     = senderRaw.trim().toLowerCase();
  final senderIsDefault =
      senderLower.isEmpty || senderLower == 'unisoft' || senderLower == 'system';
  final linksEnabled =
      (smsConfig['linksEnabled'] as bool? ?? false) && !senderIsDefault;
  final siteUrl  = smsConfig['siteUrl'] as String? ?? 'aqualink-ph.com';
  final reminder = linksEnabled
      ? ' Track it here: $siteUrl'
      : ' Check status on the AquaLink website.';

  return template
      .replaceAll('{{firstName}}', '')
      .replaceAll('{{orderId}}', displayId)
      .replaceAll('{{amount}}', amountStr)
      .replaceAll('{{unpaidLine}}', '')
    + reminder;
}

// ---------------------------------------------------------------------------
// Outcome classification
// ---------------------------------------------------------------------------

enum SmsOutcome { sent, notSent, failed }

// Reason codes stored in errorMessage that indicate an intentional skip.
const _skipCodes = {
  'invalid_phone',
  'limit_daily',
  'limit_order',
  'event_disabled',
  'rate_limit_exceeded',      // legacy — kept for old log entries
  'per_order_limit_reached',  // legacy — kept for old log entries
  'network_not_supported',
};

/// Classifies an smsLog document into SENT / NOT SENT / FAILED.
SmsOutcome smsOutcome(bool success, String? errorMessage) {
  if (success) return SmsOutcome.sent;
  if (errorMessage == null || errorMessage.isEmpty) return SmsOutcome.failed;
  if (_skipCodes.contains(errorMessage)) return SmsOutcome.notSent;
  // Actual logged string for Smart/TNT/Sun rejection (see sms.ts logSms call).
  if (errorMessage.startsWith('Network not supported')) return SmsOutcome.notSent;
  return SmsOutcome.failed;
}

/// Icon for each outcome.
IconData smsOutcomeIcon(SmsOutcome outcome) => switch (outcome) {
  SmsOutcome.sent    => Icons.check_circle_outline,
  SmsOutcome.notSent => Icons.info_outline,
  SmsOutcome.failed  => Icons.warning_amber_outlined,
};

/// Accent colour for each outcome.
Color smsOutcomeColor(SmsOutcome outcome) => switch (outcome) {
  SmsOutcome.sent    => AppColors.accent2,
  SmsOutcome.notSent => AppColors.muted,
  SmsOutcome.failed  => AppColors.warn,
};

/// Short label used in badges / filter chips.
String smsOutcomeLabel(SmsOutcome outcome) => switch (outcome) {
  SmsOutcome.sent    => 'Sent',
  SmsOutcome.notSent => 'Not sent',
  SmsOutcome.failed  => 'Failed',
};

// ---------------------------------------------------------------------------
// Human-readable reason strings
// ---------------------------------------------------------------------------

/// Plain-language explanation shown in order detail, snackbar, and log rows.
/// Never shows raw reason codes.
String smsBlockReason(String? reason) {
  return switch (reason) {
    'limit_order'             => 'Per-order limit reached for this order.',
    'limit_daily'             => 'Daily limit reached for this phone number.',
    'per_order_limit_reached' => 'Per-order limit reached for this order.',   // legacy
    'rate_limit_exceeded'     => 'Daily limit reached for this phone number.', // legacy
    'event_disabled'          => 'This SMS event is disabled in settings.',
    'disabled'                => 'SMS notifications are currently disabled.',
    'sms_disabled'            => 'SMS notifications are currently disabled.',  // legacy
    'network_not_supported'   =>
        'Network not supported. Globe and DITO only with default Sender ID.',
    'invalid_phone'     => 'Invalid or missing phone number.',
    'no_template'       => 'No SMS template for the current order status.',
    'idempotency_guard' => 'Auto-trigger already attempted for this status.',
    _ => reason ?? 'SMS was not sent.',
  };
}

/// Plain-language reason derived from a stored errorMessage field.
/// Used in the SMS log tab and order detail SMS history rows.
String smsLogReason(String? errorMessage) {
  if (errorMessage == null || errorMessage.isEmpty) return 'SMS was not sent.';
  if (errorMessage.startsWith('Network not supported')) {
    return 'Network not supported — Globe and DITO only.';
  }
  return smsBlockReason(errorMessage);
}

/// Whether the current order status is eligible for a manual SMS send.
bool smsEligibleStatus(String status) =>
    _smsStatusKeys.containsKey(status) || status == 'In Transit';
