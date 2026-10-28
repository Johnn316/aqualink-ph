import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/household_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/features/household/models/household_model.dart';

/// Owner-only: "Kenzo Austria wants to join Albino House" with Approve /
/// Decline pills; several requests → "2 people want to join …" + a list.
/// Renders nothing when there are no pending requests.
class HouseholdRequestsBanner extends StatefulWidget {
  const HouseholdRequestsBanner({super.key});
  @override
  State<HouseholdRequestsBanner> createState() => _HouseholdRequestsBannerState();
}

class _HouseholdRequestsBannerState extends State<HouseholdRequestsBanner> {
  final Set<String> _busy = {};

  Future<void> _act(String fn, HouseholdRequestModel r) async {
    setState(() => _busy.add(r.uid));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await HouseholdService.call(fn, {'uid': r.uid});
      messenger.showSnackBar(SnackBar(
        content: Text(fn == 'approveMember'
            ? '${r.name} joined your household.'
            : 'Request from ${r.name} declined.'),
        behavior: SnackBarBehavior.floating,
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(friendlyError(e)),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ));
    } finally {
      if (mounted) setState(() => _busy.remove(r.uid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = HouseholdService.instance;
    return ValueListenableBuilder<List<HouseholdRequestModel>>(
      valueListenable: svc.pendingRequests,
      builder: (context, reqs, _) {
        if (reqs.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder<HouseholdModel?>(
          valueListenable: svc.household,
          builder: (context, hh, _) {
            final hhName = (hh?.name.isNotEmpty ?? false) ? hh!.name : 'your household';
            final title = reqs.length == 1
                ? '${reqs.first.name} wants to join $hhName'
                : '${reqs.length} people want to join $hhName';
            return Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.accent.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.group_add_outlined, size: 18, color: AppColors.accent),
                  const SizedBox(width: 8),
                  Expanded(child: Text(title,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                          color: AppColors.text))),
                ]),
                const SizedBox(height: 8),
                ...reqs.map((r) => _row(r, showName: reqs.length > 1)),
              ]),
            );
          },
        );
      },
    );
  }

  Widget _row(HouseholdRequestModel r, {required bool showName}) {
    final busy = _busy.contains(r.uid);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          if (showName || r.leavingHouseholdId.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 120),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                if (showName)
                  Text(r.name, style: TextStyle(fontSize: 13,
                      fontWeight: FontWeight.w600, color: AppColors.text)),
                if (r.leavingHouseholdId.isNotEmpty)
                  Text('Will leave their own household',
                      style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ]),
            ),
          _pill('Approve', AppColors.accent2, filled: true,
              onTap: busy ? null : () => _act('approveMember', r)),
          _pill('Decline', AppColors.muted, filled: false,
              onTap: busy ? null : () => _act('declineMember', r)),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color,
      {required bool filled, VoidCallback? onTap}) {
    return SizedBox(
      height: 44,
      child: filled
          ? ElevatedButton(
              onPressed: onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: color, foregroundColor: Colors.white,
                elevation: 0, shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 18)),
              child: Text(label, style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600)),
            )
          : OutlinedButton(
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.text2,
                side: BorderSide(color: color),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 18)),
              child: Text(label, style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600)),
            ),
    );
  }
}

/// Requester's status: pending / "You joined X" / "Your request to join X
/// was declined." Approved and declined can be dismissed (per update).
class JoinRequestBanner extends StatefulWidget {
  const JoinRequestBanner({super.key});
  @override
  State<JoinRequestBanner> createState() => _JoinRequestBannerState();
}

class _JoinRequestBannerState extends State<JoinRequestBanner> {
  String _key(JoinRequestState jr) =>
      'aq_jr_${jr.householdId}_${jr.status}_${jr.updatedAt?.millisecondsSinceEpoch ?? 0}';

  bool _dismissed(JoinRequestState jr) {
    try {
      return web.window.localStorage.getItem(_key(jr)) != null;
    } catch (_) {
      return false;
    }
  }

  void _dismiss(JoinRequestState jr) {
    try {
      web.window.localStorage.setItem(_key(jr), '1');
    } catch (_) {}
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final svc = HouseholdService.instance;
    return ValueListenableBuilder<JoinRequestState?>(
      valueListenable: svc.joinRequest,
      builder: (context, jr, _) => ValueListenableBuilder<String>(
        valueListenable: svc.householdId,
        builder: (context, hid, _) {
          if (jr == null) return const SizedBox.shrink();
          final name = jr.householdName.isNotEmpty ? jr.householdName : 'the household';
          final String text;
          final Color color;
          final IconData icon;
          var canDismiss = true;
          switch (jr.status) {
            case 'approved':
              // Left or removed since — the old news no longer applies.
              if (hid != jr.householdId) return const SizedBox.shrink();
              text = 'You joined $name';
              color = AppColors.accent2;
              icon = Icons.check_circle_outline;
            case 'declined':
              text = 'Your request to join $name was declined.';
              color = AppColors.danger;
              icon = Icons.info_outline;
            default:
              if (hid == jr.householdId) return const SizedBox.shrink();
              text = 'Waiting for the owner of $name to approve your request.';
              color = AppColors.warn;
              icon = Icons.hourglass_empty_rounded;
              canDismiss = false;
          }
          if (canDismiss && _dismissed(jr)) return const SizedBox.shrink();
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              border: Border.all(color: color.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(text, style: TextStyle(fontSize: 13,
                    fontWeight: FontWeight.w600, color: AppColors.text)),
              )),
              if (canDismiss)
                IconButton(
                  tooltip: 'Dismiss',
                  onPressed: () => _dismiss(jr),
                  icon: Icon(Icons.close, size: 16, color: AppColors.muted),
                ),
            ]),
          );
        },
      ),
    );
  }
}
