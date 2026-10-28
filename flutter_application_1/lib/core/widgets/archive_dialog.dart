import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/archive_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

/// Shared "Archive …?" dialog. Archiving replaces every hard delete: the
/// record moves to the admin Archive screen (restore or delete there) and is
/// purged automatically 30 days later when auto-purge is on.
/// Returns true when the record was archived.
Future<bool> showArchiveDialog(BuildContext context, {
  required String type, required String id, required String label,
  String noun = 'record',
}) async {
  final reasonCtrl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      var working = false;
      String? error;
      return StatefulBuilder(builder: (ctx, setS) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Archive this $noun?',
            style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.bold)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('It disappears from every list and total. An admin can restore it '
                'from Archive; it is deleted for good 30 days later if auto-purge is on.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Reason (optional)', counterText: ''),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!, style: TextStyle(color: AppColors.danger, fontSize: 12)),
            ],
          ]),
        ),
        actions: [
          TextButton(
            onPressed: working ? null : () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: AppColors.muted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.warn,
                foregroundColor: Colors.white, elevation: 0),
            onPressed: working ? null : () async {
              setS(() { working = true; error = null; });
              try {
                await ArchiveService.archiveItem(type, id, reason: reasonCtrl.text.trim());
                if (ctx.mounted) Navigator.pop(ctx, true);
              } catch (e) {
                setS(() { working = false; error = friendlyError(e); });
              }
            },
            child: working
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Archive'),
          ),
        ],
      ));
    },
  );
  reasonCtrl.dispose();
  if (ok == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Archived. An admin can restore it from Archive.'),
      backgroundColor: AppColors.warn,
    ));
  }
  return ok == true;
}
