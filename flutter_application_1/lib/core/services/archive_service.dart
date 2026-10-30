import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_application_1/core/services/session_service.dart';

/// Recycle bin (functions/src/archive.ts). Archiving moves the record into
/// `archive/`, so it disappears from every screen and every total; an admin
/// can restore it or delete it permanently.
class ArchiveService {
  static final _fns = FirebaseFunctions.instanceFor(region: 'asia-southeast1');
  static CollectionReference<Map<String, dynamic>> get archive =>
      FirebaseFirestore.instance.collection('archive');

  static Future<Map<String, dynamic>> _call(String name, Map<String, dynamic> data) async {
    final res = await _fns.httpsCallable(name).call(SessionService.stamp(data));
    final d = res.data;
    return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
  }

  /// type: order | logbook | customer | expense | gallon | staff
  static Future<void> archiveItem(String type, String id, {String reason = ''}) =>
      _call('archiveItem', {'type': type, 'id': id, 'reason': reason});

  static Future<void> restore(String archiveId) =>
      _call('restoreArchivedItem', {'archiveId': archiveId});

  static Future<void> deletePermanently(String archiveId) =>
      _call('deleteArchivedItem', {'archiveId': archiveId});

  static Future<int> emptyArchive(String confirm) async =>
      ((await _call('emptyArchive', {'confirm': confirm}))['deleted'] as num? ?? 0).toInt();

  static Future<void> setAutoPurge(bool enabled) =>
      _call('setArchiveAutoPurge', {'enabled': enabled});

  /// Items archived over 30 days ago; dryRun only lists them.
  static Future<Map<String, dynamic>> purge({required bool dryRun}) =>
      _call('purgeArchiveNow', {'dryRun': dryRun});
}
