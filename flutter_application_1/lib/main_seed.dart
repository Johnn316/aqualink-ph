// Run: flutter run -d chrome -t lib/main_seed.dart
// Purpose: seed Firestore with _demo:true flagged data for the AquaLink PH defense demo.
// Wipe then Seed is safe to run repeatedly — Wipe removes every _demo:true doc first.
// This file has no connection to main.dart; it never ships in the production build.
// Delete after the defense if desired.

// ignore_for_file: avoid_print

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

// ─── Firebase init (same credentials as main.dart) ───────────────────────────

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey:            'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
      authDomain:        'aqualink-ph.firebaseapp.com',
      projectId:         'aqualink-ph',
      storageBucket:     'aqualink-ph.firebasestorage.app',
      messagingSenderId: '128246091405',
      appId:             '1:128246091405:web:30ce802a12500c807edcc4',
    ),
  );
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'AquaLink Seed Tool',
    home: _SeedScreen(),
  ));
}

// ─── UI ──────────────────────────────────────────────────────────────────────

class _SeedScreen extends StatefulWidget {
  const _SeedScreen();
  @override
  State<_SeedScreen> createState() => _SeedScreenState();
}

class _SeedScreenState extends State<_SeedScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  bool   _loggedIn = false;
  bool   _busy     = false;
  String _log      = '';

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _append(String line) {
    setState(() => _log = '$_log\n$line');
    print(line);
  }

  Future<void> _login() async {
    setState(() { _busy = true; _log = ''; });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
      );
      setState(() => _loggedIn = true);
      _append('✓ Logged in as ${_emailCtrl.text.trim()}');
    } catch (e) {
      _append('✗ Login failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _wipe() async {
    setState(() { _busy = true; });
    _append('── Wiping demo data ─────────────────');
    final db = FirebaseFirestore.instance;
    final collections = ['customers', 'orders', 'gallons', 'inventory', 'expenses'];
    for (final col in collections) {
      final snap = await db.collection(col)
          .where('_demo', isEqualTo: true)
          .get();
      if (snap.docs.isEmpty) { _append('  $col: nothing to wipe'); continue; }
      // batch delete in chunks of 400
      var batch = db.batch();
      int count = 0;
      for (final d in snap.docs) {
        batch.delete(d.reference);
        count++;
        if (count % 400 == 0) {
          await batch.commit();
          batch = db.batch();
        }
      }
      if (count % 400 != 0) await batch.commit();
      _append('  $col: wiped ${snap.docs.length} doc(s)');
    }
    _append('── Wipe complete ─────────────────────');
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _seed() async {
    setState(() { _busy = true; });
    _append('── Seeding demo data ─────────────────');
    final db  = FirebaseFirestore.instance;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'DEMO_SEED';

    try {
      // 1. Customers ─────────────────────────────────────────────────────────
      _append('Writing customers…');
      var batch = db.batch();
      for (final e in _customerDocs().entries) {
        batch.set(db.collection('customers').doc(e.key), e.value);
      }
      await batch.commit();
      _append('  12 customers written');

      // 2. Gallons (before orders so gallonIds can reference them) ──────────
      _append('Writing gallons…');
      batch = db.batch();
      for (final e in _gallonDocs().entries) {
        batch.set(db.collection('gallons').doc(e.key), e.value);
      }
      await batch.commit();
      _append('  ${_gallonDocs().length} gallon docs written');

      // 3. Inventory ─────────────────────────────────────────────────────────
      _append('Writing inventory…');
      batch = db.batch();
      for (final item in _inventoryDocs()) {
        batch.set(db.collection('inventory').doc(item['_id'] as String), item);
      }
      await batch.commit();
      _append('  5 inventory items written');

      // 4. Orders (in chunks — 75 docs) ─────────────────────────────────────
      _append('Writing orders…');
      final orders = _orderDocs();
      batch = db.batch();
      int written = 0;
      for (final o in orders) {
        batch.set(db.collection('orders').doc(), o);
        written++;
        if (written % 400 == 0) { await batch.commit(); batch = db.batch(); }
      }
      await batch.commit();
      _append('  $written orders written');

      // 5. Expenses ──────────────────────────────────────────────────────────
      _append('Writing expenses…');
      final expenses = _expenseDocs(uid);
      batch = db.batch();
      for (final e in expenses) {
        batch.set(db.collection('expenses').doc(), e);
      }
      await batch.commit();
      _append('  ${expenses.length} expenses written');

      _append('');
      _append('══ SEED COMPLETE ══════════════════════════════');
      _append('Expected figures for July 2026:');
      _append('  Gross Revenue : ₱4,515');
      _append('  Expenses      : ₱2,015');
      _append('  Net Profit    : ₱2,500');
      _append('  Transactions  : 17  (non-cancelled)');
      _append('Monthly revenue bars: Feb ₱1,390 · Mar ₱2,350');
      _append('  Apr ₱2,595 · May ₱3,635 · Jun ₱2,250 · Jul ₱4,515');
    } catch (e, st) {
      _append('✗ ERROR: $e');
      _append('$st');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cleanInventory() async {
    setState(() => _busy = true);
    _append('── Clean Inventory ──────────────────');
    final db  = FirebaseFirestore.instance;
    final col = db.collection('inventory');

    // Read every doc — no filter (we want to see the full state)
    final snap = await col.get();
    _append('  Found ${snap.docs.length} total doc(s)');

    // Group by name
    final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> byName = {};
    for (final doc in snap.docs) {
      final name = doc.data()['name'] as String? ?? '';
      (byName[name] ??= []).add(doc);
    }

    final List<DocumentReference> toDelete = [];
    final Map<String, QueryDocumentSnapshot<Map<String, dynamic>>> kept = {};

    for (final entry in byName.entries) {
      final name = entry.key;
      final docs = entry.value;

      if (!_kTargetNames.contains(name)) {
        // Not a target item — delete every copy
        for (final d in docs) {
          toDelete.add(d.reference);
          _append('  DELETE (non-target): "$name" [${d.id}]');
        }
      } else {
        // Target item — keep the copy with the highest 'total'; delete the rest
        final sorted = List.of(docs)
          ..sort((a, b) {
            final aT = (a.data()['total'] as num?)?.toInt() ?? 0;
            final bT = (b.data()['total'] as num?)?.toInt() ?? 0;
            return bT.compareTo(aT); // descending
          });
        kept[name] = sorted.first;
        _append('  KEEP: "$name" [${sorted.first.id}]'
            ' (total=${sorted.first.data()['total'] ?? 0})');
        for (final d in sorted.skip(1)) {
          toDelete.add(d.reference);
          _append('  DELETE (duplicate): "$name" [${d.id}]'
              ' (total=${d.data()['total'] ?? 0})');
        }
      }
    }

    // Execute deletions
    if (toDelete.isNotEmpty) {
      var batch = db.batch();
      int n = 0;
      for (final ref in toDelete) {
        batch.delete(ref);
        n++;
        if (n % 400 == 0) { await batch.commit(); batch = db.batch(); }
      }
      if (n % 400 != 0) await batch.commit();
      _append('  Deleted ${toDelete.length} doc(s)');
    } else {
      _append('  Nothing to delete');
    }

    // Create any target items that were completely absent
    int created = 0;
    for (final name in _kTargetNames) {
      if (!kept.containsKey(name)) {
        await col.add(Map<String, dynamic>.from(_kDefaultInventory[name]!));
        _append('  CREATED (was missing): "$name"');
        created++;
      }
    }

    final finalCount = kept.length + created;
    _append('');
    _append('── Complete: ${kept.length} kept'
        ' · ${toDelete.length} deleted · $created created');
    _append('   Inventory now has $finalCount doc(s) — target: 3');
    _append(finalCount == 3
        ? '   ✓ Exactly 3 items confirmed. Safe to run again (idempotent).'
        : '   ✗ Unexpected count ($finalCount) — check Firestore manually.');

    if (mounted) setState(() => _busy = false);
  }

  Future<void> _backfillLiveOrders() async {
    setState(() => _busy = true);
    _append('── Backfill isHistorical:false ───────');
    final db = FirebaseFirestore.instance;
    try {
      _append('  Reading all order docs…');
      final snap = await db.collection('orders').get();
      _append('  Read ${snap.docs.length} total doc(s)');

      // Find docs where isHistorical field is entirely absent (not true, not false).
      final toFix = snap.docs.where((d) {
        return !d.data().containsKey('isHistorical');
      }).toList();

      if (toFix.isEmpty) {
        _append('  No docs missing isHistorical — nothing to do.');
        _append('  ✓ streamLiveOrders() is safe to use.');
        if (mounted) setState(() => _busy = false);
        return;
      }

      _append('  Found ${toFix.length} doc(s) missing the field — writing isHistorical:false…');
      var batch = db.batch();
      int count = 0;
      for (final doc in toFix) {
        batch.update(doc.reference, {'isHistorical': false});
        count++;
        if (count % 400 == 0) {
          await batch.commit();
          _append('  Batch committed ($count of ${toFix.length})…');
          batch = db.batch();
        }
      }
      if (count % 400 != 0) await batch.commit();
      _append('  Done — $count doc(s) updated.');
      _append('  ✓ streamLiveOrders() will now return these documents.');
    } catch (e) {
      _append('  ERROR: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _migrateSubscribedCustomers() async {
    setState(() => _busy = true);
    _append('── Migrate Subscribed → Regular ──────');
    final db = FirebaseFirestore.instance;
    try {
      final snap = await db.collection('customers')
          .where('type', isEqualTo: 'Subscribed')
          .get();
      if (snap.docs.isEmpty) {
        _append('  No customers with type "Subscribed" found — nothing to do.');
      } else {
        _append('  Found ${snap.docs.length} customer(s) to migrate…');
        var batch = db.batch();
        int count = 0;
        for (final doc in snap.docs) {
          batch.update(doc.reference, {'type': 'Regular'});
          count++;
          if (count % 400 == 0) {
            await batch.commit();
            _append('  Batch committed ($count of ${snap.docs.length})…');
            batch = db.batch();
          }
        }
        if (count % 400 != 0) await batch.commit();
        _append('  Done — $count customer(s) updated to "Regular".');
      }
    } catch (e) {
      _append('  ERROR: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _importHistorical() async {
    setState(() => _busy = true);
    _append('── Import Historical Data ────────────');
    final db     = FirebaseFirestore.instance;
    final bundle = DefaultAssetBundle.of(context);

    try {
      // Step 1: clear existing historical+demo orders to allow safe re-run
      _append('Clearing existing historical records…');
      final existing = await db.collection('orders')
          .where('isHistorical', isEqualTo: true)
          .where('_demo', isEqualTo: true)
          .get();
      if (existing.docs.isNotEmpty) {
        var delBatch = db.batch();
        int dc = 0;
        for (final d in existing.docs) {
          delBatch.delete(d.reference);
          dc++;
          if (dc % 400 == 0) { await delBatch.commit(); delBatch = db.batch(); }
        }
        if (dc % 400 != 0) await delBatch.commit();
        _append('  Cleared ${existing.docs.length} existing historical record(s)');
      } else {
        _append('  Nothing to clear');
      }

      // Step 2: load JSON from assets
      _append('Loading historical_orders.json…');
      final raw = await bundle.loadString('assets/historical_orders.json');
      final List<dynamic> records = jsonDecode(raw) as List<dynamic>;
      _append('  Loaded ${records.length} records');

      // Step 3: write in batches of 400
      _append('Writing to Firestore…');
      var batch = db.batch();
      int written = 0;
      int batchNum = 1;
      for (final item in records) {
        final r = item as Map<String, dynamic>;
        final dateStr = r['date'] as String;
        final parts = dateStr.split('-');
        final dt = DateTime(
          int.parse(parts[0]),
          int.parse(parts[1]),
          int.parse(parts[2]),
          12, 0, 0,
        );
        final doc = <String, dynamic>{
          'customerName':    r['customerName'] ?? '',
          'customerContact': '',
          'address':         r['address'] ?? '',
          'amount':          (r['amount'] as num).toDouble(),
          'quantity':        (r['quantity'] as num).toInt(),
          'orderCategory':   r['orderCategory'] ?? 'Refill',
          'type':            r['type'] ?? 'Delivery',
          'paymentMethod':   'Cash',
          'paymentStatus':   'Paid',
          'status':          'Delivered',
          'createdAt':       Timestamp.fromDate(dt),
          'customerId':      '',
          'isHistorical':    true,
          'pointsAwarded':   true,
          '_demo':           true,
        };
        batch.set(db.collection('orders').doc(), doc);
        written++;
        if (written % 400 == 0) {
          await batch.commit();
          _append('  Batch $batchNum committed ($written of ${records.length})…');
          batchNum++;
          batch = db.batch();
        }
      }
      if (written % 400 != 0) {
        await batch.commit();
        _append('  Batch $batchNum committed (final)');
      }

      _append('');
      _append('══ IMPORT COMPLETE ════════════════════════════');
      _append('  ${records.length} historical orders written');
      _append('  isHistorical: true  |  _demo: true  |  status: Delivered');
      _append('  Re-run is safe — existing records are cleared first.');
    } catch (e, st) {
      _append('✗ ERROR: $e');
      _append('$st');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _purgeOrphanPhoneIndex() async {
    setState(() => _busy = true);
    _append('── Purge Orphan phoneIndex entries ──');
    final db = FirebaseFirestore.instance;
    try {
      final snap = await db.collection('phoneIndex').get();
      _append('  Found ${snap.docs.length} phoneIndex doc(s)');
      if (snap.docs.isEmpty) {
        _append('  Nothing to do.');
        if (mounted) setState(() => _busy = false);
        return;
      }

      final List<DocumentReference> toDelete = [];
      for (final doc in snap.docs) {
        final uid = doc.data()['uid'] as String?;
        if (uid == null || uid.isEmpty) {
          _append('  ORPHAN (no uid field): ${doc.id}');
          toDelete.add(doc.reference);
          continue;
        }
        final userDoc = await db.collection('users').doc(uid).get();
        if (!userDoc.exists) {
          _append('  ORPHAN (no users doc): ${doc.id} → uid=$uid');
          toDelete.add(doc.reference);
        }
      }

      if (toDelete.isEmpty) {
        _append('  No orphans found — all ${snap.docs.length} entries have a users doc.');
      } else {
        var batch = db.batch();
        int n = 0;
        for (final ref in toDelete) {
          batch.delete(ref);
          n++;
          if (n % 400 == 0) { await batch.commit(); batch = db.batch(); }
        }
        if (n % 400 != 0) await batch.commit();
        _append('  Deleted $n orphan(s).');
      }

      _append('── Done: ${snap.docs.length} scanned · ${toDelete.length} deleted'
          ' · ${snap.docs.length - toDelete.length} kept');
    } catch (e) {
      _append('  ERROR: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('AquaLink PH — Demo Data Seeder',
                  style: TextStyle(color: Colors.white, fontSize: 20,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text('Writes _demo:true flagged documents. Wipe before re-seeding.',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              const SizedBox(height: 24),

              if (!_loggedIn) ...[
                _field('Admin email', _emailCtrl, false),
                const SizedBox(height: 10),
                _field('Password', _passCtrl, true),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _login,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF3B82F6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: _busy
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('Login', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
              ] else ...[
                Row(children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _busy ? null : _wipe,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFEF4444),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Wipe Demo Data',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _busy ? null : _seed,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: const Text('Seed Demo Data',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _cleanInventory,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Clean Inventory',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _importHistorical,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF6366F1),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Import Historical Data',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _migrateSubscribedCustomers,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0F766E),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Migrate: Subscribed → Regular (one-time)',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _backfillLiveOrders,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF7C3AED),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Backfill isHistorical:false on Live Orders (one-time)',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _busy ? null : _purgeOrphanPhoneIndex,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Purge Orphan phoneIndex Entries',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Recommended: tap Wipe first, then Seed — safe to run multiple times.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 11)),
              ],

              if (_log.isNotEmpty) ...[
                const SizedBox(height: 20),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _log.trimLeft(),
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 12,
                          fontFeatures: [FontFeature('tnum')],
                          height: 1.6,
                        ),
                      ),
                    ),
                  ),
                ),
              ] else
                const Spacer(),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _field(String label, TextEditingController ctrl, bool obscure) =>
      TextField(
        controller: ctrl,
        obscureText: obscure,
        style: const TextStyle(color: Colors.white, fontSize: 13),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          filled: true,
          fillColor: const Color(0xFF1E293B),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF334155))),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF334155))),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF3B82F6))),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// DATA SECTION
// ═══════════════════════════════════════════════════════════════════════════

// ─── Customer info lookup ─────────────────────────────────────────────────
// index 0 = fullName, 1 = contact, 2 = address
const Map<String, List<String>> _ci = {
  'demo_c01': ['Maria Santos',            '09171234567', '12 Rizal Ave, Caloocan City'],
  'demo_c02': ['Jose Reyes',              '09281234568', '34 Bonifacio St, Caloocan City'],
  'demo_c03': ['Lourdes Bautista',        '09391234569', '56 Magsaysay Blvd, Caloocan City'],
  'demo_c04': ['Roberto Dela Cruz',       '09471234570', '78 Del Monte Ave, Caloocan City'],
  'demo_c05': ['Evangeline Flores',       '09561234571', '90 A. Mabini St, Caloocan City'],
  'demo_c06': ['Mark Anthony Villanueva', '09651234572', '23 P. Burgos St, Caloocan City'],
  'demo_c07': ['Teresa Ramos',            '09171234573', '45 Grace Park Ave, Caloocan City'],
  'demo_c08': ['Danilo Mendoza',          '09281234574', '67 8th Ave, Caloocan City'],
  'demo_c09': ['Glenda Castillo',         '09391234575', '89 Samson Rd, Caloocan City'],
  'demo_c10': ['Fernando Aquino',         '09471234576', '11 R. Magsaysay Ave, Caloocan City'],
  'demo_c11': ['Rosario Delos Santos',    '09561234577', '33 7th Ave, Caloocan City'],
  'demo_c12': ['Noel Pascual',            '09651234578', '55 Bagong Barrio, Caloocan City'],
};

// ─── Gallon pools by customer (used in refill gallonIds) ──────────────────
const Map<String, List<String>> _gp = {
  'demo_c01': ['demo_g_01','demo_g_02','demo_g_03','demo_g_04'],
  'demo_c02': ['demo_g_05','demo_g_06','demo_g_07','demo_g_08'],
  'demo_c03': ['demo_g_09','demo_g_10','demo_g_11','demo_g_12'],
  'demo_c04': ['demo_g_13','demo_g_14','demo_g_15'],
  'demo_c05': ['demo_g_16','demo_g_17','demo_g_18','demo_g_19','demo_g_20'],
  'demo_c06': ['demo_g_21','demo_g_22','demo_g_23','demo_g_24'],
  'demo_c07': ['demo_g_25','demo_g_26','demo_g_27'],
  'demo_c08': ['demo_g_28','demo_g_29','demo_g_30'],
};

// Returns the first [n] gallon IDs from a customer's pool
List<String> _g(String cid, int n) => _gp[cid]!.take(n).toList();

// Cash tender (nearest ₱50 ceiling) and change
double _ct(double amt) => ((amt / 50).ceil() * 50).toDouble();

// ─── Build a Firestore-ready order map ────────────────────────────────────
Map<String, dynamic> _o({
  required String cid,
  required int    qty,
  required double amt,
  required String cat,   // 'New Gallon' | 'Refill'
  required String typ,   // 'Walk-in' | 'Delivery'
  required String pay,   // 'Cash' | 'GCash'
  required String pSt,   // 'Paid' | 'Unpaid'
  required String sSt,   // 'Completed'|'Delivered'|'Pending'|'Cancelled'
  required int yr, required int mo, required int dy,
  List<String> gids = const [],
  String? gcashRef,
  String? notes,
}) {
  final c = _ci[cid]!;
  final isPaidCash = pay == 'Cash' && pSt == 'Paid';
  final tender = isPaidCash ? _ct(amt) : null;
  final change = tender != null ? tender - amt : null;
  return {
    'customerId':      cid,
    'customerName':    c[0],
    'customerContact': c[1],
    'address':         c[2],
    'quantity':        qty,
    'amount':          amt,
    'orderCategory':   cat,
    'type':            typ,
    'paymentMethod':   pay,
    'paymentStatus':   pSt,
    'status':          sSt,
    'createdAt':       Timestamp.fromDate(DateTime(yr, mo, dy)),
    if (gids.isNotEmpty)  'gallonIds':     gids,
    'gcashRefNumber': ?gcashRef,
    'cashTendered':   ?tender,
    'change':         ?change,
    'notes':          ?notes,
    'isHistorical': false,
    '_demo': true,
  };
}

// ─── Build a Firestore-ready expense map ──────────────────────────────────
Map<String, dynamic> _e({
  required double amt,
  required String cat,
  required String desc,
  required int yr, required int mo, required int dy,
  required String uid,
}) => {
  'amount':      amt,
  'category':    cat,
  'description': desc,
  'date':        Timestamp.fromDate(DateTime(yr, mo, dy)),
  'createdBy':   uid,
  '_demo':       true,
};

// ─── Customers (12) ───────────────────────────────────────────────────────
Map<String, Map<String, dynamic>> _customerDocs() => {
  'demo_c01': {
    'fullName': 'Maria Santos',            'contact': '09171234567',
    'address':  '12 Rizal Ave, Caloocan City',        'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c02': {
    'fullName': 'Jose Reyes',              'contact': '09281234568',
    'address':  '34 Bonifacio St, Caloocan City',     'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c03': {
    'fullName': 'Lourdes Bautista',        'contact': '09391234569',
    'address':  '56 Magsaysay Blvd, Caloocan City',  'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c04': {
    'fullName': 'Roberto Dela Cruz',       'contact': '09471234570',
    'address':  '78 Del Monte Ave, Caloocan City',    'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c05': {
    'fullName': 'Evangeline Flores',       'contact': '09561234571',
    'address':  '90 A. Mabini St, Caloocan City',    'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c06': {
    'fullName': 'Mark Anthony Villanueva', 'contact': '09651234572',
    'address':  '23 P. Burgos St, Caloocan City',    'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c07': {
    'fullName': 'Teresa Ramos',            'contact': '09171234573',
    'address':  '45 Grace Park Ave, Caloocan City',  'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c08': {
    'fullName': 'Danilo Mendoza',          'contact': '09281234574',
    'address':  '67 8th Ave, Caloocan City',         'type': 'Regular',
    'verified': true,  '_demo': true,
  },
  'demo_c09': {
    'fullName': 'Glenda Castillo',         'contact': '09391234575',
    'address':  '89 Samson Rd, Caloocan City',       'type': 'Regular',
    'verified': false, '_demo': true,
  },
  'demo_c10': {
    'fullName': 'Fernando Aquino',         'contact': '09471234576',
    'address':  '11 R. Magsaysay Ave, Caloocan City','type': 'Regular',
    'verified': false, '_demo': true,
  },
  'demo_c11': {
    'fullName': 'Rosario Delos Santos',    'contact': '09561234577',
    'address':  '33 7th Ave, Caloocan City',         'type': 'New',
    'verified': false, '_demo': true,
  },
  'demo_c12': {
    'fullName': 'Noel Pascual',            'contact': '09651234578',
    'address':  '55 Bagong Barrio, Caloocan City',   'type': 'New',
    'verified': false, '_demo': true,
  },
};

// ─── Gallons (30 docs — seeded before orders that reference them) ─────────
Map<String, Map<String, dynamic>> _gallonDocs() {
  final now = Timestamp.fromDate(DateTime(2026, 1, 15));
  Map<String, Map<String, dynamic>> docs = {};

  void add(String id, String cid, int fillCount, String code) {
    final c = _ci[cid]!;
    docs[id] = {
      'gallonCode':     code,
      'qrCode':         'AQUALINK:$code:$cid',
      'customerId':     cid,
      'customerName':   c[0],
      'status':         'In Use',
      'fillCount':      fillCount,
      'condition':      'Good',
      'registeredFrom': 'demo_seed',
      'createdAt':      now,
      'lastUpdated':    now,
      '_demo':          true,
    };
  }

  // c01 — 4 gallons
  add('demo_g_01', 'demo_c01', 5, 'GAL-DEMO-001');
  add('demo_g_02', 'demo_c01', 5, 'GAL-DEMO-002');
  add('demo_g_03', 'demo_c01', 5, 'GAL-DEMO-003');
  add('demo_g_04', 'demo_c01', 4, 'GAL-DEMO-004');
  // c02 — 4 gallons
  add('demo_g_05', 'demo_c02', 4, 'GAL-DEMO-005');
  add('demo_g_06', 'demo_c02', 4, 'GAL-DEMO-006');
  add('demo_g_07', 'demo_c02', 3, 'GAL-DEMO-007');
  add('demo_g_08', 'demo_c02', 3, 'GAL-DEMO-008');
  // c03 — 4 gallons
  add('demo_g_09', 'demo_c03', 4, 'GAL-DEMO-009');
  add('demo_g_10', 'demo_c03', 4, 'GAL-DEMO-010');
  add('demo_g_11', 'demo_c03', 3, 'GAL-DEMO-011');
  add('demo_g_12', 'demo_c03', 3, 'GAL-DEMO-012');
  // c04 — 3 gallons
  add('demo_g_13', 'demo_c04', 3, 'GAL-DEMO-013');
  add('demo_g_14', 'demo_c04', 3, 'GAL-DEMO-014');
  add('demo_g_15', 'demo_c04', 2, 'GAL-DEMO-015');
  // c05 — 5 gallons (Regular, frequent customer)
  add('demo_g_16', 'demo_c05', 7, 'GAL-DEMO-016');
  add('demo_g_17', 'demo_c05', 7, 'GAL-DEMO-017');
  add('demo_g_18', 'demo_c05', 6, 'GAL-DEMO-018');
  add('demo_g_19', 'demo_c05', 6, 'GAL-DEMO-019');
  add('demo_g_20', 'demo_c05', 5, 'GAL-DEMO-020');
  // c06 — 4 gallons (Regular)
  add('demo_g_21', 'demo_c06', 5, 'GAL-DEMO-021');
  add('demo_g_22', 'demo_c06', 5, 'GAL-DEMO-022');
  add('demo_g_23', 'demo_c06', 4, 'GAL-DEMO-023');
  add('demo_g_24', 'demo_c06', 4, 'GAL-DEMO-024');
  // c07 — 3 gallons
  add('demo_g_25', 'demo_c07', 2, 'GAL-DEMO-025');
  add('demo_g_26', 'demo_c07', 2, 'GAL-DEMO-026');
  add('demo_g_27', 'demo_c07', 1, 'GAL-DEMO-027');
  // c08 — 3 gallons
  add('demo_g_28', 'demo_c08', 2, 'GAL-DEMO-028');
  add('demo_g_29', 'demo_c08', 2, 'GAL-DEMO-029');
  add('demo_g_30', 'demo_c08', 1, 'GAL-DEMO-030');

  return docs;
}

// ─── Inventory cleanup constants ─────────────────────────────────────────

const Set<String> _kTargetNames = {
  '5-Gallon Container',
  'Large Bottle 1L',
  'Small Bottle 500ml',
};

// Canonical defaults used when a target item is missing after cleanup.
// Stock numbers are zeroed deliberately — real live data is never overwritten,
// only missing items are created so staff can enter real counts.
const Map<String, Map<String, Object>> _kDefaultInventory = {
  '5-Gallon Container': {
    'name': '5-Gallon Container', 'category': 'Gallon', 'unit': 'pcs',
    'total': 0, 'available': 0, 'outInUse': 0, 'damaged': 0,
    'reorderLevel': 10,
  },
  'Large Bottle 1L': {
    'name': 'Large Bottle 1L', 'category': 'Supply', 'unit': 'pcs',
    'total': 0, 'available': 0, 'outInUse': 0, 'damaged': 0,
    'reorderLevel': 10,
  },
  'Small Bottle 500ml': {
    'name': 'Small Bottle 500ml', 'category': 'Supply', 'unit': 'pcs',
    'total': 0, 'available': 0, 'outInUse': 0, 'damaged': 0,
    'reorderLevel': 10,
  },
};

// ─── Inventory (3 sellable end-products) ──────────────────────────────────
List<Map<String, dynamic>> _inventoryDocs() => [
  {
    '_id': 'demo_inv_01',
    'name': '5-Gallon Container', 'category': 'Gallon',  'unit': 'pcs',
    'total': 200, 'available': 110, 'outInUse': 80, 'damaged': 10,
    'reorderLevel': 30, '_demo': true,
  },
  {
    '_id': 'demo_inv_02',
    'name': 'Large Bottle 1L',    'category': 'Supply',  'unit': 'pcs',
    'total': 100, 'available': 80, 'outInUse': 0,  'damaged': 0,
    'reorderLevel': 20, '_demo': true,
  },
  {
    '_id': 'demo_inv_03',
    'name': 'Small Bottle 500ml', 'category': 'Supply',  'unit': 'pcs',
    'total': 200, 'available': 150,'outInUse': 0,  'damaged': 0,
    'reorderLevel': 30, '_demo': true,
  },
];

// ─── Orders (75 total across Feb–Jul 2026) ────────────────────────────────
// Walk-in done  → status: 'Completed' (matches Quick Sale dialog, orders_screen:2010)
// Delivery done → status: 'Delivered' (matches delivery_screen:318)
// Pricing: Refill ₱35/gallon-jug · New Gallon ₱150/unit
//
// July gross revenue (paid, non-cancelled) = ₱4,515
// July transactions (non-cancelled) = 17
List<Map<String, dynamic>> _orderDocs() => [

  // ── February 2026 — gross ₱1,390 (7 paid, 1 pending-unpaid) ─────────────
  _o(cid:'demo_c01', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:2, dy:3),
  _o(cid:'demo_c05', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:2, dy:6,  gids:_g('demo_c05',4)),
  _o(cid:'demo_c02', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:2, dy:10, gids:_g('demo_c02',3)),
  _o(cid:'demo_c10', qty:2, amt:300, cat:'New Gallon', typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:2, dy:13, gcashRef:'9181234567'),
  _o(cid:'demo_c03', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:2, dy:17, gids:_g('demo_c03',3)),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:2, dy:20, gids:_g('demo_c06',4)),
  _o(cid:'demo_c07', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:2, dy:24),
  _o(cid:'demo_c04', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Unpaid', sSt:'Pending',   yr:2026, mo:2, dy:27, gids:_g('demo_c04',3)),

  // ── March 2026 — gross ₱2,350 (9 paid, 1 cancelled) ─────────────────────
  _o(cid:'demo_c11', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:3, dy:3),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:3, dy:6,  gids:_g('demo_c01',4)),
  _o(cid:'demo_c12', qty:3, amt:450, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:3, dy:9),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:3, dy:12, gids:_g('demo_c05',5), gcashRef:'9271234567'),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:3, dy:15, gids:_g('demo_c03',4)),
  _o(cid:'demo_c08', qty:3, amt:450, cat:'New Gallon', typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:3, dy:18),
  _o(cid:'demo_c02', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:3, dy:21, gids:_g('demo_c02',4)),
  _o(cid:'demo_c06', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:3, dy:25, gids:_g('demo_c06',3)),
  _o(cid:'demo_c09', qty:3, amt:450, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:3, dy:28),
  _o(cid:'demo_c07', qty:2, amt:70,  cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Unpaid', sSt:'Cancelled', yr:2026, mo:3, dy:30, gids:_g('demo_c07',2)),

  // ── April 2026 — gross ₱2,595 (11 paid, 1 pending-unpaid) ───────────────
  _o(cid:'demo_c01', qty:4, amt:600, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:2),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:4, dy:5,  gids:_g('demo_c05',5)),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:8,  gids:_g('demo_c03',4)),
  _o(cid:'demo_c07', qty:3, amt:450, cat:'New Gallon', typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:4, dy:11, gcashRef:'9381234567'),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:14, gids:_g('demo_c01',4)),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:4, dy:17, gids:_g('demo_c06',4)),
  _o(cid:'demo_c10', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:20),
  _o(cid:'demo_c02', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:4, dy:22, gids:_g('demo_c02',4)),
  _o(cid:'demo_c04', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:25, gids:_g('demo_c04',3)),
  _o(cid:'demo_c08', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:4, dy:27, gids:_g('demo_c08',3)),
  _o(cid:'demo_c11', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:4, dy:29),
  _o(cid:'demo_c05', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Unpaid', sSt:'Pending',   yr:2026, mo:4, dy:30, gids:_g('demo_c05',4)),

  // ── May 2026 — gross ₱3,635 (13 paid, 1 pending-unpaid) ─────────────────
  _o(cid:'demo_c12', qty:3, amt:450, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:2),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:5,  gids:_g('demo_c01',4)),
  _o(cid:'demo_c02', qty:4, amt:600, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:8),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:11, gids:_g('demo_c05',5), gcashRef:'9481234567'),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:14, gids:_g('demo_c03',4)),
  _o(cid:'demo_c06', qty:4, amt:600, cat:'New Gallon', typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:17),
  _o(cid:'demo_c07', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:20, gids:_g('demo_c07',3)),
  _o(cid:'demo_c08', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:22, gids:_g('demo_c08',3)),
  _o(cid:'demo_c04', qty:3, amt:450, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:25),
  _o(cid:'demo_c02', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:27, gids:_g('demo_c02',4)),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:28, gids:_g('demo_c01',4)),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:5, dy:30, gids:_g('demo_c06',4)),
  _o(cid:'demo_c09', qty:3, amt:450, cat:'New Gallon', typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:5, dy:31),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Unpaid', sSt:'Pending',   yr:2026, mo:5, dy:31, gids:_g('demo_c05',5)),

  // ── June 2026 — gross ₱2,250 (11 paid, 1 pending, 1 cancelled) ──────────
  _o(cid:'demo_c02', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:3,  gids:_g('demo_c02',4)),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:6, dy:6,  gids:_g('demo_c05',5)),
  _o(cid:'demo_c07', qty:3, amt:450, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:9),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:6, dy:11, gids:_g('demo_c06',4), gcashRef:'9671234567'),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:14, gids:_g('demo_c03',4)),
  _o(cid:'demo_c10', qty:3, amt:450, cat:'New Gallon', typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:6, dy:16),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:19, gids:_g('demo_c01',4)),
  _o(cid:'demo_c08', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:6, dy:21, gids:_g('demo_c08',3)),
  _o(cid:'demo_c11', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:24),
  _o(cid:'demo_c04', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:6, dy:26, gids:_g('demo_c04',3)),
  _o(cid:'demo_c07', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:6, dy:28, gids:_g('demo_c07',3)),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Unpaid', sSt:'Pending',   yr:2026, mo:6, dy:29, gids:_g('demo_c05',5)),
  _o(cid:'demo_c02', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Unpaid', sSt:'Cancelled', yr:2026, mo:6, dy:30, gids:_g('demo_c02',3)),

  // ── July 2026 — gross ₱4,515 (16 paid, 1 pending-unpaid, 1 cancelled) ───
  // Transactions (non-cancelled) = 17
  _o(cid:'demo_c01', qty:4, amt:600, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:2),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:3,  gids:_g('demo_c05',5), gcashRef:'9871234560'),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:5,  gids:_g('demo_c03',4)),
  _o(cid:'demo_c09', qty:5, amt:750, cat:'New Gallon', typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:7,  gcashRef:'9129876543', notes:'Please call on arrival'),
  _o(cid:'demo_c12', qty:4, amt:600, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:9),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:11, gids:_g('demo_c06',4)),
  _o(cid:'demo_c11', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:13),
  _o(cid:'demo_c02', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:14, gids:_g('demo_c02',4), gcashRef:'9871239874'),
  _o(cid:'demo_c04', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:16, gids:_g('demo_c04',3)),
  _o(cid:'demo_c10', qty:2, amt:300, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:18),
  _o(cid:'demo_c08', qty:3, amt:105, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:20, gids:_g('demo_c08',3)),
  _o(cid:'demo_c01', qty:4, amt:140, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:22, gids:_g('demo_c01',4)),
  _o(cid:'demo_c05', qty:5, amt:175, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:23, gids:_g('demo_c05',5)),
  _o(cid:'demo_c07', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:24, gids:_g('demo_c07',3)),
  _o(cid:'demo_c02', qty:4, amt:600, cat:'New Gallon', typ:'Walk-in',  pay:'Cash',  pSt:'Paid',   sSt:'Completed', yr:2026, mo:7, dy:25),
  _o(cid:'demo_c06', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'Cash',  pSt:'Paid',   sSt:'Delivered', yr:2026, mo:7, dy:26, gids:_g('demo_c06',4)),
  _o(cid:'demo_c03', qty:4, amt:140, cat:'Refill',     typ:'Delivery', pay:'GCash', pSt:'Unpaid', sSt:'Pending',   yr:2026, mo:7, dy:28, gids:_g('demo_c03',4)),
  _o(cid:'demo_c01', qty:3, amt:105, cat:'Refill',     typ:'Walk-in',  pay:'Cash',  pSt:'Unpaid', sSt:'Cancelled', yr:2026, mo:7, dy:29, gids:_g('demo_c01',3)),
];

// ─── Expenses (18 across Feb–Jul 2026) ────────────────────────────────────
// July total = ₱2,015 → Net Profit tile: ₱4,515 − ₱2,015 = ₱2,500
// createdBy is set to the logged-in admin's uid at seed time.
List<Map<String, dynamic>> _expenseDocs(String uid) => [

  // February — ₱6,250 (startup heavy: rent + labor)
  _e(amt:3500, cat:'Rent',      desc:'Monthly store rent',                        yr:2026, mo:2, dy:1,  uid:uid),
  _e(amt: 900, cat:'Utilities', desc:'Electricity and water supply',              yr:2026, mo:2, dy:5,  uid:uid),
  _e(amt:1200, cat:'Labor',     desc:'Staff wages for February',                  yr:2026, mo:2, dy:10, uid:uid),
  _e(amt: 650, cat:'Supplies',  desc:'Jug seals, cups, and gloves',               yr:2026, mo:2, dy:15, uid:uid),

  // March — ₱1,800 (no rent → modest positive month)
  _e(amt: 700, cat:'Utilities', desc:'Electricity and water supply',              yr:2026, mo:3, dy:5,  uid:uid),
  _e(amt: 800, cat:'Labor',     desc:'Staff wages for March',                     yr:2026, mo:3, dy:10, uid:uid),
  _e(amt: 300, cat:'Supplies',  desc:'Replacement caps and jug seals',            yr:2026, mo:3, dy:20, uid:uid),

  // April — ₱4,850 (rent month → negative, tighter month)
  _e(amt:3500, cat:'Rent',        desc:'Monthly store rent',                      yr:2026, mo:4, dy:1,  uid:uid),
  _e(amt: 750, cat:'Utilities',   desc:'Electricity and water supply',            yr:2026, mo:4, dy:8,  uid:uid),
  _e(amt: 600, cat:'Maintenance', desc:'Pump and filter servicing',               yr:2026, mo:4, dy:20, uid:uid),

  // May — ₱2,600 (healthy positive month)
  _e(amt: 900, cat:'Utilities',   desc:'Electricity and water supply',            yr:2026, mo:5, dy:5,  uid:uid),
  _e(amt:1200, cat:'Labor',       desc:'Staff wages for May',                     yr:2026, mo:5, dy:10, uid:uid),
  _e(amt: 500, cat:'Other',       desc:'Business permit renewal fee',             yr:2026, mo:5, dy:25, uid:uid),

  // June — ₱1,900 (modest positive, no rent)
  _e(amt: 800, cat:'Utilities',   desc:'Electricity and water supply',            yr:2026, mo:6, dy:5,  uid:uid),
  _e(amt: 600, cat:'Maintenance', desc:'Water filtration maintenance',            yr:2026, mo:6, dy:18, uid:uid),
  _e(amt: 500, cat:'Supplies',    desc:'Jug seals and packaging materials',       yr:2026, mo:6, dy:25, uid:uid),

  // July — ₱2,015  ← THIS MONTH (drives the Net Profit tile)
  _e(amt: 900, cat:'Utilities',   desc:'Electricity and water supply',            yr:2026, mo:7, dy:5,  uid:uid),
  _e(amt: 615, cat:'Supplies',    desc:'Jug seals, caps, and packaging',          yr:2026, mo:7, dy:12, uid:uid),
  _e(amt: 500, cat:'Maintenance', desc:'Equipment and filter servicing',          yr:2026, mo:7, dy:18, uid:uid),
];
