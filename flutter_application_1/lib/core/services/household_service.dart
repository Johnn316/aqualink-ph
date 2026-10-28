import 'dart:async';

import 'package:flutter_application_1/core/services/session_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_application_1/features/household/models/household_model.dart';

/// One place for the signed-in customer's household state, shared by the
/// layout badge, the Home banner and the Profile household card.
///
/// Reads only what the rules allow in every state:
///  • customers/{uid}                 — own doc (householdId, role, joinRequest)
///  • households/{hid}                — only while a member (householdId set)
///  • households/{hid}/requests       — only while OWNER (members are denied,
///    which is what used to raise "Could not load join requests")
class HouseholdService {
  HouseholdService._();
  static final instance = HouseholdService._();

  final householdId     = ValueNotifier<String>('');
  final role            = ValueNotifier<String>('');
  final household       = ValueNotifier<HouseholdModel?>(null);
  final pendingRequests = ValueNotifier<List<HouseholdRequestModel>>(const []);
  final joinRequest     = ValueNotifier<JoinRequestState?>(null);

  String _uid = '';
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _custSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _hhSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?    _reqSub;

  /// Starts listening for [uid]; safe to call repeatedly.
  void init(String uid) {
    if (uid.isEmpty || uid == _uid) return;
    stop();
    _uid = uid;
    _custSub = FirebaseFirestore.instance
        .collection('customers').doc(uid).snapshots()
        .listen(_onCustomer, onError: (Object e) {
      debugPrint('[HouseholdService] customer listener: $e');
    });
  }

  void stop() {
    _custSub?.cancel();
    _custSub = null;
    _stopHousehold();
    _uid = '';
    householdId.value = '';
    role.value = '';
    joinRequest.value = null;
  }

  void _onCustomer(DocumentSnapshot<Map<String, dynamic>> snap) {
    final d   = snap.data() ?? const {};
    final hid = d['householdId']   as String? ?? '';
    final r   = d['householdRole'] as String? ?? '';
    joinRequest.value = JoinRequestState.fromMap(d['joinRequest']);
    final hidChanged  = hid != householdId.value;
    final roleChanged = r != role.value;
    householdId.value = hid;
    role.value        = r;
    if (!hidChanged && !roleChanged) return;
    _stopHousehold();
    if (hid.isEmpty) return;

    final hRef = FirebaseFirestore.instance.collection('households').doc(hid);
    _hhSub = hRef.snapshots().listen((s) {
      // Dissolved household: the doc is gone — show no household, no error.
      household.value = s.exists ? HouseholdModel.fromMap(s.id, s.data()!) : null;
    }, onError: (Object e) {
      debugPrint('[HouseholdService] household listener: $e');
      household.value = null;
    });

    if (r == 'owner') {
      _reqSub = hRef.collection('requests')
          .where('status', isEqualTo: 'pending')
          .snapshots()
          .listen((s) {
        pendingRequests.value = s.docs
            .map((doc) => HouseholdRequestModel.fromMap(doc.id, doc.data()))
            .toList();
      }, onError: (Object e) {
        debugPrint('[HouseholdService] requests listener: $e');
        pendingRequests.value = const [];
      });
    }
  }

  void _stopHousehold() {
    _hhSub?.cancel();
    _reqSub?.cancel();
    _hhSub = null;
    _reqSub = null;
    household.value = null;
    pendingRequests.value = const [];
  }

  static Future<void> call(String fn, Map<String, dynamic> data) =>
      FirebaseFunctions.instanceFor(region: 'asia-southeast1')
          .httpsCallable(fn)
          .call(SessionService.stamp(data));
}
