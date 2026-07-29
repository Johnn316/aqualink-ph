import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';

// Caps numeric input at [max] — blocks any digit that would exceed it.
class _MaxValueFormatter extends TextInputFormatter {
  final int max;
  _MaxValueFormatter(this.max);
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue old, TextEditingValue next) {
    if (next.text.isEmpty) return next;
    final v = int.tryParse(next.text);
    if (v == null || v > max) return old;
    return next;
  }
}

class CustomerOrderScreen extends StatefulWidget {
  /// Called after a successful order so the layout can switch to the
  /// History tab automatically.
  final VoidCallback? onOrderPlaced;

  const CustomerOrderScreen({super.key, this.onOrderPlaced});
  @override
  State<CustomerOrderScreen> createState() => _CustomerOrderScreenState();
}

class _CustomerOrderScreenState extends State<CustomerOrderScreen> {
  final _addressCtrl    = TextEditingController();
  final _notesCtrl      = TextEditingController();
  final _billCtrl       = TextEditingController();
  final _gcashRefCtrl   = TextEditingController();

  // 'Refill' | 'New Gallon'
  String _orderCategory  = 'Refill';
  int    _quantity       = 1;
  String _orderType      = 'Delivery';
  String _paymentMethod  = 'Cash';
  bool   _loading        = false;
  String? _error;
  String? _success;

  // Bill amount input (Cash only)
  bool   _showBillInput = false;
  double _cashTendered  = 0;

  String _customerName    = '';
  String _customerContact = '';

  // Inventory snapshot (used for New Gallon stock check)
  int  _availableStock = -1;
  bool _stockLoading   = true;

  // Refill — customer's registered gallons
  List<Map<String, dynamic>> _myGallons       = [];
  Set<String>                _selectedGallonIds = {};
  bool                       _gallonsLoading  = true;

  static const _refillPrice    = 30.0;
  static const _newGallonPrice = 150.0;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _loadProfile();
    _loadStock();
    _loadMyGallons();

    _billCtrl.addListener(() {
      final v = double.tryParse(_billCtrl.text) ?? 0;
      if (v != _cashTendered) setState(() => _cashTendered = v);
    });
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _addressCtrl.dispose();
    _notesCtrl.dispose();
    _billCtrl.dispose();
    _gcashRefCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  // ── Load customer profile + saved address ─────────────────────────────────
  Future<void> _loadProfile() async {
    final name    = await AuthService.getDisplayName();
    final contact = await AuthService.getContact();
    final user    = AuthService.currentUser;
    if (!mounted) return;
    setState(() {
      _customerName    = name ?? '';
      _customerContact = (contact != null && contact.isNotEmpty)
          ? contact
          : (user?.email ?? '');
    });

    if (user != null) {
      try {
        final doc = await FirestoreService.getCustomer(user.uid);
        if (doc.exists && mounted) {
          final data = doc.data() as Map<String, dynamic>?;
          final savedAddress = data?['address'] as String? ?? '';
          if (savedAddress.isNotEmpty) {
            setState(() => _addressCtrl.text = savedAddress);
          }
        }
      } catch (_) {}
    }
  }

  // ── Load current gallon stock (for New Gallon orders) ─────────────────────
  Future<void> _loadStock() async {
    try {
      final snap = await FirestoreService.inventory
          .where('name', isEqualTo: '5-Gallon Container')
          .limit(1)
          .get();
      if (mounted) {
        if (snap.docs.isEmpty) {
          setState(() { _availableStock = 999; _stockLoading = false; });
        } else {
          final data = snap.docs.first.data() as Map<String, dynamic>;
          setState(() {
            _availableStock = (data['available'] as int? ?? 0);
            _stockLoading = false;
          });
        }
      }
    } catch (_) {
      if (mounted) setState(() { _availableStock = 999; _stockLoading = false; });
    }
  }

  // ── Load customer's registered gallons (for Refill orders) ────────────────
  Future<void> _loadMyGallons() async {
    final user = AuthService.currentUser;
    if (user == null) {
      setState(() => _gallonsLoading = false);
      return;
    }
    try {
      final snap = await FirestoreService.gallons
          .where('customerId', isEqualTo: user.uid)
          .get();
      if (mounted) {
        setState(() {
          _myGallons = snap.docs
              .map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>})
              .toList();
          _gallonsLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _gallonsLoading = false);
    }
  }

  bool get _outOfStock =>
      _orderCategory == 'New Gallon' && !_stockLoading && _availableStock < _quantity;
  bool get _lowStock =>
      _orderCategory == 'New Gallon' && !_stockLoading &&
      _availableStock > 0 && _availableStock <= 5;

  double get _unitPrice =>
      _orderCategory == 'Refill' ? _refillPrice : _newGallonPrice;

  int get _effectiveQty =>
      _orderCategory == 'Refill' ? _selectedGallonIds.length : _quantity;

  // ── Place order ───────────────────────────────────────────────────────────
  Future<void> _placeOrder() async {
    final qty   = _effectiveQty;
    final total = qty * _unitPrice;

    if (_orderCategory == 'Refill' && _selectedGallonIds.isEmpty) {
      setState(() => _error = 'Please select at least one gallon to refill.');
      return;
    }
    if (_orderType == 'Delivery' && _addressCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Please enter your delivery address.');
      return;
    }
    if (_outOfStock) {
      setState(() => _error =
          'Not enough gallons in stock. Please try a smaller quantity or check back later.');
      return;
    }
    if (_paymentMethod == 'Cash' && _showBillInput && _cashTendered > 0) {
      if (_cashTendered < total) {
        setState(() => _error =
            'Bill amount (₱${_cashTendered.toStringAsFixed(0)}) is less than '
            'the total (₱${total.toStringAsFixed(0)}). Please enter a sufficient bill.');
        return;
      }
    }

    setState(() { _loading = true; _error = null; _success = null; });
    bool inventoryDeducted = false;
    try {
      final user = AuthService.currentUser;
      if (user == null) throw Exception('Not logged in. Please sign in again.');

      final change = (_paymentMethod == 'Cash' && _cashTendered >= total)
          ? _cashTendered - total
          : null;

      final orderData = <String, dynamic>{
        'customerId':      user.uid,
        'customerName':    _customerName.isNotEmpty ? _customerName : 'Customer',
        'customerContact': _customerContact,
        'address':         _orderType == 'Delivery'
                               ? _addressCtrl.text.trim()
                               : 'Pick-up — Station',
        'quantity':        qty,
        'amount':          total,
        'orderCategory':   _orderCategory,
        'type':            _orderType,
        'paymentMethod':   _paymentMethod,
        'paymentStatus':   'Unpaid',
        'status':          'Pending',
        'notes':           _notesCtrl.text.trim(),
        if (_orderCategory == 'Refill' && _selectedGallonIds.isNotEmpty)
          'gallonIds': _selectedGallonIds.toList(),
      };

      if (_paymentMethod == 'Cash' && _cashTendered >= total) {
        orderData['cashTendered'] = _cashTendered;
        orderData['change']       = change;
      }
      if (_paymentMethod == 'GCash' && _gcashRefCtrl.text.trim().isNotEmpty) {
        orderData['gcashRefNumber'] = _gcashRefCtrl.text.trim();
      }

      // Only deduct container stock for New Gallon orders.
      if (_orderCategory == 'New Gallon') {
        await FirestoreService.deductInventoryByName('5-Gallon Container', qty);
        inventoryDeducted = true;
      }

      await FirestoreService.addOrder(orderData);

      // Save delivery address back to profile
      if (_orderType == 'Delivery' && _addressCtrl.text.trim().isNotEmpty) {
        try {
          await FirebaseFirestore.instance
              .collection('customers')
              .doc(user.uid)
              .set({'address': _addressCtrl.text.trim()},
                  SetOptions(merge: true));
        } catch (_) {}
      }

      final changeMsg = (change != null && change > 0)
          ? '  Change: ₱${change.toStringAsFixed(0)}.'
          : '';
      setState(() {
        _success = 'Order placed! Total ₱${total.toStringAsFixed(0)}.$changeMsg '
            'The station will confirm shortly.';
        _quantity = 1;
        _selectedGallonIds = {};
        _notesCtrl.clear();
        _billCtrl.clear();
        _gcashRefCtrl.clear();
        _cashTendered  = 0;
        _showBillInput = false;
      });

      _loadStock();

      if (widget.onOrderPlaced != null) {
        await Future.delayed(const Duration(seconds: 2));
        if (mounted) widget.onOrderPlaced!();
      }
    } catch (e) {
      if (inventoryDeducted) {
        try {
          await FirestoreService.restoreInventoryByName('5-Gallon Container', _effectiveQty);
        } catch (_) {}
      }
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final qty    = _effectiveQty;
    final total  = qty * _unitPrice;
    final change = (_cashTendered > 0 && _cashTendered >= total)
        ? _cashTendered - total
        : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // ── Order Category Toggle ────────────────────────────────────
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: AppColors.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: ['Refill', 'New Gallon'].map((cat) {
                final active   = _orderCategory == cat;
                final isRefill = cat == 'Refill';
                return Expanded(child: GestureDetector(
                  onTap: () => setState(() {
                    _orderCategory     = cat;
                    _selectedGallonIds = {};
                    _error             = null;
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: active
                          ? (isRefill ? AppColors.accent2 : AppColors.accent)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(isRefill ? Icons.recycling : Icons.add_circle_outline,
                          size: 15,
                          color: active ? Colors.white : AppColors.muted),
                      const SizedBox(width: 6),
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(cat, style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w700,
                            color: active ? Colors.white : AppColors.muted)),
                        Text(
                          isRefill
                              ? '₱${_refillPrice.toStringAsFixed(0)}/gal'
                              : '₱${_newGallonPrice.toStringAsFixed(0)}/gal',
                          style: TextStyle(
                              fontSize: 9,
                              color: active
                                  ? Colors.white.withValues(alpha: 0.8)
                                  : AppColors.muted),
                        ),
                      ]),
                    ]),
                  ),
                ));
              }).toList()),
            ),
            const SizedBox(height: 12),

            // ── Refill: gallon selector ──────────────────────────────────
            if (_orderCategory == 'Refill') ...[
              _label('Select Gallon(s) to Refill'),
              const SizedBox(height: 6),
              if (_gallonsLoading)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.accent2),
                  ),
                )
              else if (_myGallons.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(children: [
                    Icon(Icons.water_drop_outlined, size: 36,
                        color: AppColors.muted.withValues(alpha: 0.4)),
                    const SizedBox(height: 8),
                    Text('No registered gallons found.',
                        style: TextStyle(fontSize: 13, color: AppColors.text,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      'You need to own a gallon first.\n'
                      'Switch to "New Gallon" to purchase one.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: AppColors.muted),
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () => setState(() {
                        _orderCategory = 'New Gallon';
                        _error = null;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.1),
                          border: Border.all(
                              color: AppColors.accent.withValues(alpha: 0.4)),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text('Switch to New Gallon',
                            style: TextStyle(fontSize: 12,
                                color: AppColors.accent,
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ]),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    children: _myGallons.asMap().entries.map((entry) {
                      final g       = entry.value;
                      final id      = g['id'] as String;
                      final code    = g['gallonCode'] as String? ?? id;
                      final status  = g['status']    as String? ?? 'Available';
                      final fills   = g['fillCount'] as int?    ?? 0;
                      final selected = _selectedGallonIds.contains(id);
                      final isLast  = entry.key == _myGallons.length - 1;

                      return GestureDetector(
                        onTap: () => setState(() {
                          if (selected) {
                            _selectedGallonIds.remove(id);
                          } else {
                            _selectedGallonIds.add(id);
                          }
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: selected
                                ? AppColors.accent2.withValues(alpha: 0.07)
                                : Colors.transparent,
                            border: !isLast
                                ? Border(bottom: BorderSide(
                                    color: AppColors.border))
                                : null,
                            borderRadius: isLast
                                ? const BorderRadius.vertical(
                                    bottom: Radius.circular(10))
                                : null,
                          ),
                          child: Row(children: [
                            // Checkbox
                            Container(
                              width: 20, height: 20,
                              decoration: BoxDecoration(
                                color: selected
                                    ? AppColors.accent2
                                    : AppColors.surface2,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: selected
                                      ? AppColors.accent2
                                      : AppColors.border,
                                ),
                              ),
                              child: selected
                                  ? const Icon(Icons.check,
                                      size: 13, color: Colors.white)
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            // Gallon icon
                            Container(
                              width: 36, height: 36,
                              decoration: BoxDecoration(
                                color: AppColors.accent2.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(Icons.water_drop,
                                  size: 18, color: AppColors.accent2),
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(code, style: TextStyle(
                                    fontSize: 13, color: AppColors.text,
                                    fontWeight: FontWeight.w600,
                                    fontFamily: 'monospace')),
                                Text('Fills: $fills  ·  Status: $status',
                                    style: TextStyle(
                                        fontSize: 10, color: AppColors.muted)),
                              ],
                            )),
                            // Status chip
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppColors.accent2.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text('₱${_refillPrice.toStringAsFixed(0)}',
                                  style: TextStyle(
                                      fontSize: 11, color: AppColors.accent2,
                                      fontWeight: FontWeight.w700)),
                            ),
                          ]),
                        ),
                      );
                    }).toList(),
                  ),
                ),

              if (_selectedGallonIds.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.accent2.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(
                        color: AppColors.accent2.withValues(alpha: 0.3)),
                  ),
                  child: Row(children: [
                    Icon(Icons.check_circle_outline,
                        size: 14, color: AppColors.accent2),
                    const SizedBox(width: 8),
                    Text(
                      '${_selectedGallonIds.length} gallon'
                      '${_selectedGallonIds.length > 1 ? 's' : ''} selected  '
                      '·  Total: ₱${(_selectedGallonIds.length * _refillPrice).toStringAsFixed(0)}',
                      style: TextStyle(fontSize: 12, color: AppColors.accent2,
                          fontWeight: FontWeight.w600),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 16),
            ],

            // ── New Gallon: product card + stock ─────────────────────────
            if (_orderCategory == 'New Gallon') ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  Container(
                    width: 72, height: 72,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          AppColors.accent.withValues(alpha: 0.15),
                          const Color(0xFF0B8CE0).withValues(alpha: 0.08),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.2)),
                    ),
                    child: Stack(alignment: Alignment.center, children: [
                      Icon(Icons.water_drop_rounded,
                          size: 38, color: AppColors.accent.withValues(alpha: 0.3)),
                      Icon(Icons.water_drop, size: 26, color: AppColors.accent),
                    ]),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('New 5-Gallon Container',
                          style: TextStyle(fontSize: 15,
                              fontWeight: FontWeight.bold, color: AppColors.text)),
                      const SizedBox(height: 3),
                      Text('Includes container + first fill',
                          style: TextStyle(fontSize: 11, color: AppColors.muted)),
                      const SizedBox(height: 6),
                      Row(children: [
                        Text('₱${_newGallonPrice.toStringAsFixed(0)}',
                            style: TextStyle(fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: AppColors.accent)),
                        const SizedBox(width: 6),
                        Text('per gallon',
                            style: TextStyle(fontSize: 11, color: AppColors.muted)),
                      ]),
                    ],
                  )),
                  if (!_stockLoading)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _availableStock == 0
                            ? AppColors.danger.withValues(alpha: 0.1)
                            : _lowStock
                                ? AppColors.warn.withValues(alpha: 0.1)
                                : AppColors.accent2.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: _availableStock == 0
                                ? AppColors.danger.withValues(alpha: 0.3)
                                : _lowStock
                                    ? AppColors.warn.withValues(alpha: 0.3)
                                    : AppColors.accent2.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        _availableStock == 0
                            ? 'Out of\nStock'
                            : _lowStock
                                ? '$_availableStock\nleft'
                                : '$_availableStock\navail.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 10, fontWeight: FontWeight.w600,
                            color: _availableStock == 0
                                ? AppColors.danger
                                : _lowStock ? AppColors.warn : AppColors.accent2),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 12),

              if (!_stockLoading) ...[
                if (_availableStock == 0)
                  _infoBanner(Icons.inventory_2_outlined, 'Out of stock',
                    'No new gallons currently available.', AppColors.danger)
                else if (_lowStock)
                  _infoBanner(Icons.warning_amber_rounded, 'Almost sold out!',
                    'Only $_availableStock gallon${_availableStock > 1 ? "s" : ""} remaining.',
                    AppColors.warn),
                const SizedBox(height: 12),
              ],

              // Quantity stepper (New Gallon only)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _label('Quantity'),
                  const SizedBox(height: 10),
                  Row(children: [
                    _qtyBtn(Icons.remove, () {
                      if (_quantity > 1) setState(() => _quantity--);
                    }),
                    const SizedBox(width: 16),
                    Text('$_quantity', style: TextStyle(
                        fontSize: 22, fontWeight: FontWeight.bold,
                        color: AppColors.text)),
                    const SizedBox(width: 16),
                    _qtyBtn(Icons.add, () {
                      if (!_stockLoading && _quantity < _availableStock) {
                        setState(() => _quantity++);
                      } else if (_availableStock == 999) {
                        setState(() => _quantity++);
                      }
                    }),
                    const Spacer(),
                    Text('₱$total',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700,
                            color: AppColors.accent)),
                  ]),
                  const SizedBox(height: 4),
                  Text('₱${_newGallonPrice.toStringAsFixed(0)} per gallon (container + fill)',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                ]),
              ),
              const SizedBox(height: 16),
            ],

            // ── Order Type ───────────────────────────────────────────────
            _label('Order Type'),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border)),
              child: Row(children: ['Delivery', 'Pick-up'].map((t) {
                final active = _orderType == t;
                return Expanded(child: GestureDetector(
                  onTap: () => setState(() { _orderType = t; _error = null; }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    decoration: BoxDecoration(
                      color: active ? AppColors.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(t == 'Delivery' ? Icons.delivery_dining : Icons.shopping_bag_outlined,
                          size: 14, color: active ? Colors.white : AppColors.muted),
                      const SizedBox(width: 6),
                      Text(t, style: TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: active ? Colors.white : AppColors.muted)),
                    ]),
                  ),
                ));
              }).toList()),
            ),
            const SizedBox(height: 16),

            // ── Address (Delivery only) ──────────────────────────────────
            if (_orderType == 'Delivery') ...[
              _label('Delivery Address'),
              const SizedBox(height: 6),
              TextField(
                controller: _addressCtrl,
                maxLines: 2,
                style: TextStyle(fontSize: 13, color: AppColors.text),
                decoration: _inputDeco('Enter your complete delivery address'),
              ),
              const SizedBox(height: 16),
            ],

            // ── Payment Method ───────────────────────────────────────────
            _label('Payment Method'),
            const SizedBox(height: 6),
            Row(children: [
              _payBtn('Cash',  Icons.payments_outlined,
                  'Pay at station / on delivery'),
              const SizedBox(width: 8),
              _payBtn('GCash', Icons.phone_android_outlined,
                  'Send screenshot to confirm'),
            ]),
            const SizedBox(height: 6),
            if (_paymentMethod == 'Cash')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(children: [
                  Icon(Icons.info_outline, size: 12, color: AppColors.muted),
                  const SizedBox(width: 6),
                  Expanded(child: Text(
                    'Cash — pay at the station or upon delivery.',
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  )),
                ]),
              )
            else if (_paymentMethod == 'GCash')
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _label('GCash Reference Number (optional)'),
                const SizedBox(height: 4),
                TextField(
                  controller: _gcashRefCtrl,
                  style: TextStyle(fontSize: 13, color: AppColors.text),
                  keyboardType: TextInputType.number,
                  decoration: _inputDeco('e.g. 1234567890'),
                ),
                const SizedBox(height: 4),
                Text(
                  'Leave blank if you don\'t have the ref number yet.',
                  style: TextStyle(fontSize: 10, color: AppColors.muted),
                ),
              ]),
            const SizedBox(height: 12),

            // ── Bill Amount (Cash only) ───────────────────────────────────
            if (_paymentMethod == 'Cash') ...[
              GestureDetector(
                onTap: () => setState(() {
                  _showBillInput = !_showBillInput;
                  if (!_showBillInput) {
                    _billCtrl.clear();
                    _cashTendered = 0;
                  }
                }),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  decoration: BoxDecoration(
                    color: _showBillInput
                        ? AppColors.accent.withValues(alpha: 0.08)
                        : AppColors.surface2,
                    border: Border.all(
                        color: _showBillInput
                            ? AppColors.accent.withValues(alpha: 0.4)
                            : AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(children: [
                    Icon(Icons.payments_outlined, size: 15,
                        color: _showBillInput ? AppColors.accent : AppColors.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Enter Bill Amount',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                            color: _showBillInput ? AppColors.accent : AppColors.text2))),
                    Icon(_showBillInput
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 18,
                        color: _showBillInput ? AppColors.accent : AppColors.muted),
                  ]),
                ),
              ),

              if (_showBillInput) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.25)),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('HOW MUCH WILL YOU PAY WITH?',
                        style: TextStyle(fontSize: 9, color: AppColors.muted,
                            fontWeight: FontWeight.w700, letterSpacing: 0.7)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _billCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        _MaxValueFormatter(99999),
                      ],
                      style: TextStyle(fontSize: 22, color: AppColors.text,
                          fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        prefixText: '₱ ',
                        prefixStyle: TextStyle(fontSize: 18,
                            color: AppColors.muted, fontWeight: FontWeight.w600),
                        hintText: '0',
                        hintStyle: TextStyle(fontSize: 22, color: AppColors.border),
                        helperText:
                            'Enter the cash bill you will hand over  ·  digits only  ·  max ₱1,000',
                        helperStyle:
                            TextStyle(fontSize: 10, color: AppColors.muted),
                        filled: true, fillColor: AppColors.surface2,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: AppColors.border)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: AppColors.border)),
                        focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide(color: AppColors.accent)),
                      ),
                    ),
                    if (_cashTendered > 0) ...[
                      const SizedBox(height: 10),
                      if (_cashTendered < total)
                        _changeRow(Icons.warning_amber_rounded,
                            'Bill is less than total (₱$total)', AppColors.warn)
                      else
                        _changeRow(Icons.check_circle_outline,
                            'Your change: ₱${change!.toStringAsFixed(0)}',
                            AppColors.accent2),
                    ],
                  ]),
                ),
              ],
              const SizedBox(height: 16),
            ] else
              const SizedBox(height: 4),

            // ── Notes ────────────────────────────────────────────────────
            _label('Notes (Optional)'),
            const SizedBox(height: 6),
            TextField(
              controller: _notesCtrl,
              style: TextStyle(fontSize: 13, color: AppColors.text),
              decoration: _inputDeco('e.g. Leave at the gate, call on arrival'),
            ),
            const SizedBox(height: 16),

            // ── Summary banner ───────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.08),
                border: Border.all(color: AppColors.accent.withValues(alpha: 0.3)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(children: [
                Icon(Icons.receipt_long_outlined, size: 16, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  '$qty gallon${qty != 1 ? 's' : ''} · $_orderCategory · '
                  '$_orderType · $_paymentMethod · ₱$total'
                  '${change != null ? ' · Change ₱${change.toStringAsFixed(0)}' : ''}',
                  style: TextStyle(fontSize: 12, color: AppColors.accent),
                )),
              ]),
            ),
            const SizedBox(height: 14),

            if (_error   != null) _msgBox(_error!,   AppColors.danger),
            if (_success != null) _msgBox(_success!, AppColors.accent2),
            if (_error != null || _success != null) const SizedBox(height: 12),

            // ── Submit button ─────────────────────────────────────────────
            GestureDetector(
              onTap: (_loading || (_orderCategory == 'New Gallon' && _availableStock == 0))
                  ? null
                  : _placeOrder,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  gradient: (_loading || (_orderCategory == 'New Gallon' && _availableStock == 0))
                      ? null
                      : LinearGradient(
                          colors: [AppColors.accent, const Color(0xFF0B8CE0)]),
                  color: (_loading || (_orderCategory == 'New Gallon' && _availableStock == 0))
                      ? AppColors.surface2
                      : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: _loading
                    ? Center(child: SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.accent)))
                    : (_orderCategory == 'New Gallon' && _availableStock == 0)
                        ? Text('Out of Stock', textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: AppColors.muted))
                        : const Text('Place Order', textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white)),
              ),
            ),
            const SizedBox(height: 20),
          ]),
        ),
      ),
    );
  }

  // ── Widget helpers ────────────────────────────────────────────────────────

  Widget _changeRow(IconData icon, String msg, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(children: [
      Icon(icon, size: 14, color: color),
      const SizedBox(width: 8),
      Expanded(child: Text(msg,
          style: TextStyle(fontSize: 12, color: color,
              fontWeight: FontWeight.w600))),
    ]),
  );

  Widget _payBtn(String method, IconData icon, String sub) {
    final active = _paymentMethod == method;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _paymentMethod = method;
          if (method != 'Cash') {
            _showBillInput = false;
            _billCtrl.clear();
            _cashTendered = 0;
          }
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: active
                ? AppColors.accent.withValues(alpha: 0.12)
                : AppColors.surface2,
            border: Border.all(
                color: active ? AppColors.accent : AppColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(children: [
            Icon(icon, size: 18, color: active ? AppColors.accent : AppColors.muted),
            const SizedBox(height: 4),
            Text(method, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                color: active ? AppColors.accent : AppColors.text)),
            const SizedBox(height: 2),
            Text(sub, style: TextStyle(fontSize: 9, color: AppColors.muted),
                textAlign: TextAlign.center),
          ]),
        ),
      ),
    );
  }

  Widget _infoBanner(IconData icon, String title, String body, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(child: RichText(text: TextSpan(children: [
            TextSpan(text: '$title  ',
                style: TextStyle(fontSize: 12, color: color,
                    fontWeight: FontWeight.w600)),
            TextSpan(text: body,
                style: TextStyle(fontSize: 12, color: color.withValues(alpha: 0.8))),
          ]))),
        ]),
      );

  Widget _qtyBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 36, height: 36,
      decoration: BoxDecoration(
        color: AppColors.surface2,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(icon, size: 18, color: AppColors.text),
    ),
  );

  Widget _label(String text) => Text(text,
      style: TextStyle(fontSize: 12, color: AppColors.text2,
          fontWeight: FontWeight.w500));

  InputDecoration _inputDeco(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
    filled: true,
    fillColor: AppColors.surface2,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: AppColors.accent)),
  );

  Widget _msgBox(String msg, Color color) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.4)),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(msg, style: TextStyle(fontSize: 12, color: color)),
  );
}
