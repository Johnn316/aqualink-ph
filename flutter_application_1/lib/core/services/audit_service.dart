import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/core/services/current_user.dart';

/// Client-side audit entries (price/settings changes, role changes, refunds,
/// manual payment edits). firestore.rules only accepts an entry that names
/// the caller, their real role and the server time, and nobody can edit or
/// delete it. Archive / restore / delete / purge / recompute entries are
/// written by the Cloud Functions themselves.
class AuditService {
  static final _col = FirebaseFirestore.instance.collection('auditLog');

  static String _clip(String s, int n) => s.length <= n ? s : '${s.substring(0, n - 1)}…';

  static Map<String, dynamic> entry({
    required String action, required String targetType, required String targetId,
    String targetLabel = '', required String summary, String? before, String? after,
  }) => {
    'at':          FieldValue.serverTimestamp(),
    'actorUid':    CurrentUser.uid,
    'actorName':   _clip(CurrentUser.name, 100),
    'actorRole':   CurrentUser.role,
    'action':      action,
    'targetType':  targetType,
    'targetId':    _clip(targetId, 128),
    'targetLabel': _clip(targetLabel, 200),
    'summary':     _clip(summary, 500),
    'before':      ?(before == null ? null : _clip(before, 2000)),
    'after':       ?(after == null ? null : _clip(after, 2000)),
    'source':      'client',
  };

  /// Adds the entry to [batch] so it commits atomically with the change.
  static void addTo(WriteBatch batch, Map<String, dynamic> e) => batch.set(_col.doc(), e);
  static void addToTx(Transaction tx, Map<String, dynamic> e) => tx.set(_col.doc(), e);

  /// Fire-and-forget entry after a change that cannot share a batch.
  static Future<void> log({
    required String action, required String targetType, required String targetId,
    String targetLabel = '', required String summary, String? before, String? after,
  }) async {
    if (CurrentUser.uid.isEmpty) return;
    try {
      await _col.add(entry(action: action, targetType: targetType, targetId: targetId,
          targetLabel: targetLabel, summary: summary, before: before, after: after));
    } catch (e) {
      debugPrint('audit log failed ($action): $e');
    }
  }

  /// "key: old → new" lines for the fields that changed.
  static (String, String) diff(Map<String, dynamic> before, Map<String, dynamic> after) {
    final b = <String>[]; final a = <String>[];
    for (final k in {...before.keys, ...after.keys}) {
      if (k == 'updatedAt' || k == 'updatedBy' || k == 'updatedByName') continue;
      final x = before[k]; final y = after[k];
      if ('$x' == '$y') continue;
      b.add('$k: ${x ?? '—'}');
      a.add('$k: ${y ?? '—'}');
    }
    return (b.join(', '), a.join(', '));
  }
}
