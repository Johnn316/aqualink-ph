import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/features/orders/models/order_model.dart';

// Status values that have SMS templates (mirrors resolveStatusKey in sms.ts).
const _smsStatusKeys = <String, String>{
  'On the Way to Pick Up': 'onTheWayToPickUp',
  'Ready for Pickup':      'readyForPickup',
  'Delivered':             'delivered',
  // 'In Transit' is category-aware — handled separately below.
};

// Mirrors FALLBACK_TEMPLATES in sms.ts — keep in sync.
const _smsFallbacks = <String, String>{
  'onTheWayToPickUp':
    'Hi {{firstName}}, your AquaLink driver is on the way to pick up your gallon for {{orderId}}.',
  'inTransit':
    'Hi {{firstName}}, your AquaLink order {{orderId}} is on its way. '
    'Driver is heading to your location.',
  'inTransitRefill':
    "Hi {{firstName}}, your refilled AquaLink gallon {{orderId}} is on its way back. "
    "We'll be there shortly.",
  'readyForPickup':
    'Hi {{firstName}}, your AquaLink order {{orderId}} is ready for pickup '
    'at the station. See you soon!',
  'delivered':
    'Hi {{firstName}}, your AquaLink order {{orderId}} has been delivered. '
    'Thank you for choosing AquaLink.',
};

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

  final nameParts  = o.customerName.split(' ');
  final firstName  = nameParts.isNotEmpty && nameParts.first.isNotEmpty
      ? nameParts.first
      : 'Customer';
  final displayId  = 'ORD-${o.id!.substring(0, 6).toUpperCase()}';

  final senderRaw      = (smsConfig['senderId'] as String?) ?? 'Unisoft';
  final senderLower    = senderRaw.trim().toLowerCase();
  final senderIsDefault =
      senderLower.isEmpty || senderLower == 'unisoft' || senderLower == 'system';
  final linksEnabled =
      (smsConfig['linksEnabled'] as bool? ?? false) && !senderIsDefault;
  final siteUrl  = smsConfig['siteUrl'] as String? ?? 'aqualink-ph.com';
  final reminder = linksEnabled
      ? ' Track it here: $siteUrl'
      : ' Check status on the AquaLink website.';

  return template
      .replaceAll('{{firstName}}', firstName)
      .replaceAll('{{orderId}}', displayId)
    + reminder;
}

// ---------------------------------------------------------------------------
// Outcome classification
// ---------------------------------------------------------------------------

enum SmsOutcome { sent, notSent, failed }

// Reason codes stored in errorMessage that indicate an intentional skip.
const _skipCodes = {
  'invalid_phone',
  'rate_limit_exceeded',
  'per_order_limit_reached',
  'network_not_supported',  // may appear in older log entries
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
    'per_order_limit_reached' =>
        'Limit reached — this order has already received 2 SMS messages.',
    'rate_limit_exceeded' =>
        'Daily limit reached for this phone number.',
    'network_not_supported' =>
        'Network not supported. Globe and DITO only with default Sender ID.',
    'invalid_phone'     => 'Invalid or missing phone number.',
    'sms_disabled'      => 'SMS notifications are currently disabled.',
    'no_template'       => 'No SMS template for the current order status.',
    'idempotency_guard' =>
        'Auto-trigger already attempted for this status.',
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
