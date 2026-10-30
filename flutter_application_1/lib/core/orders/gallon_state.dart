/// Returns the customer-facing operational state for a gallon.
///
/// Older active refill records can have a stale stored [status] because the
/// order trigger historically updated only [location]. Prefer the active-order
/// location in that case; do not reinterpret inactive or damaged gallons.
String effectiveGallonStatus({
  required String status,
  required String location,
  required String activeOrderId,
}) {
  if (activeOrderId.isEmpty) return status;
  if (location == 'Out for delivery') return 'In Transit';
  if (location.startsWith('At station')) return 'At Station';
  return status;
}
