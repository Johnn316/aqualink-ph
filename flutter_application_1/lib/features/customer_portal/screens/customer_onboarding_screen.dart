import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/customer/customer_location_flow.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/geolocation_web.dart';

/// Registration-only onboarding. The customer document is the source of truth
/// so an interrupted flow resumes after a refresh or on another device.
class CustomerOnboardingScreen extends StatefulWidget {
  const CustomerOnboardingScreen({super.key});

  @override
  State<CustomerOnboardingScreen> createState() =>
      _CustomerOnboardingScreenState();
}

class _CustomerOnboardingScreenState extends State<CustomerOnboardingScreen> {
  final _addressController = TextEditingController();
  final _landmarkController = TextEditingController();
  int _step = 0;
  bool _saving = false;
  bool _locating = false;
  String? _error;
  double? _lat;
  double? _lng;
  double? _accuracy;
  String? _locationMessage;

  @override
  void dispose() {
    _addressController.dispose();
    _landmarkController.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final user = AuthService.currentUser;
      if (user == null) throw StateError('Please sign in again.');
      final ref = FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid);
      final result = await CustomerLocationFlow.capturePersistAndVerify(
        locate: getCurrentLocation,
        persist: (location) => ref.update({
          'lat': location.lat,
          'lng': location.lng,
          'locationAccuracy': location.accuracy,
          'updatedAt': FieldValue.serverTimestamp(),
        }),
        readBack: () async {
          final data = (await ref.get()).data() ?? {};
          final lat = (data['lat'] as num?)?.toDouble();
          final lng = (data['lng'] as num?)?.toDouble();
          final accuracy = (data['locationAccuracy'] as num?)?.toDouble();
          if (lat == null || lng == null || accuracy == null) return null;
          return (lat: lat, lng: lng, accuracy: accuracy);
        },
      );
      if (!mounted) return;
      setState(() {
        _lat = result.lat;
        _lng = result.lng;
        _accuracy = result.accuracy;
        _locationMessage =
            'Location saved. Your written address is still required.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _saveAddress() async {
    final address = _addressController.text.trim();
    if (address.isEmpty) {
      setState(() => _error = 'Please add your delivery address.');
      return;
    }
    final user = AuthService.currentUser;
    if (user == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .update({
            'address': address,
            'landmark': _landmarkController.text.trim(),
            if (_lat != null) ...{
              'lat': _lat,
              'lng': _lng,
              'locationAccuracy': _accuracy,
            },
            'updatedAt': FieldValue.serverTimestamp(),
          });
      if (mounted) setState(() => _step = 2);
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _finish() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await FirebaseFirestore.instance
          .collection('customers')
          .doc(user.uid)
          .update({
            'onboardingComplete': true,
            'onboardingCompletedAt': FieldValue.serverTimestamp(),
          });
      // CustomerLayout's existing document stream reveals the portal.
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _progress(),
                    const SizedBox(height: 28),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: KeyedSubtree(
                        key: ValueKey(_step),
                        child: switch (_step) {
                          0 => _welcomeStep(),
                          1 => _addressStep(),
                          _ => _orderingStep(),
                        },
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.danger, fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _progress() => Row(
    children: List.generate(3, (index) {
      final active = index <= _step;
      return Expanded(
        child: Container(
          height: 5,
          margin: EdgeInsets.only(right: index == 2 ? 0 : 8),
          decoration: BoxDecoration(
            color: active ? AppColors.accent : AppColors.border,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      );
    }),
  );

  Widget _welcomeStep() => _stepShell(
    icon: Icons.water_drop_rounded,
    title: 'Welcome to AquaLink PH',
    body:
        'Let’s set up your delivery details, then we’ll show you how ordering works.',
    buttonLabel: 'Set up my account',
    onPressed: () => setState(() {
      _step = 1;
      _error = null;
    }),
  );

  Widget _addressStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Icon(Icons.location_on_rounded, size: 52, color: AppColors.accent),
      const SizedBox(height: 14),
      Text(
        'Add your delivery address',
        textAlign: TextAlign.center,
        style: AppTextStyles.heading1.copyWith(color: AppColors.text),
      ),
      const SizedBox(height: 8),
      Text(
        'Enter the address a rider can read. The optional GPS pin adds a map reference and does not replace this written address.',
        textAlign: TextAlign.center,
        style: AppTextStyles.bodySmall,
      ),
      const SizedBox(height: 22),
      TextField(
        controller: _addressController,
        maxLength: 200,
        maxLines: 2,
        decoration: const InputDecoration(
          labelText: 'Delivery address',
          hintText: 'House No., Street, Barangay, City',
          prefixIcon: Icon(Icons.home_outlined),
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _landmarkController,
        maxLength: 100,
        decoration: const InputDecoration(
          labelText: 'Landmark (optional)',
          hintText: 'Near the blue gate',
          prefixIcon: Icon(Icons.place_outlined),
        ),
      ),
      const SizedBox(height: 4),
      OutlinedButton.icon(
        onPressed: _locating ? null : _useCurrentLocation,
        icon: _locating
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                _lat == null ? Icons.my_location : Icons.check_circle_outline,
              ),
        label: Text(
          _lat == null ? 'Use my current location' : 'Location saved ✓',
        ),
      ),
      if (_locationMessage != null) ...[
        const SizedBox(height: 6),
        Text(
          _locationMessage!,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: AppColors.accent2),
        ),
      ],
      const SizedBox(height: 18),
      ElevatedButton(
        onPressed: _saving ? null : _saveAddress,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Continue'),
      ),
    ],
  );

  Widget _orderingStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Icon(Icons.shopping_bag_rounded, size: 52, color: AppColors.accent),
      const SizedBox(height: 14),
      Text(
        'How ordering works',
        textAlign: TextAlign.center,
        style: AppTextStyles.heading1.copyWith(color: AppColors.text),
      ),
      const SizedBox(height: 20),
      _orderStep(
        Icons.water_drop_outlined,
        'Choose your gallons',
        'Select a refill or new gallon and your quantity.',
      ),
      _orderStep(
        Icons.payments_outlined,
        'Confirm delivery and payment',
        'Review your address, then choose Cash or GCash.',
      ),
      _orderStep(
        Icons.local_shipping_outlined,
        'Track every stage',
        'Follow your order from confirmation through delivery.',
      ),
      const SizedBox(height: 18),
      ElevatedButton(
        onPressed: _saving ? null : _finish,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Go to Home'),
      ),
    ],
  );

  Widget _stepShell({
    required IconData icon,
    required String title,
    required String body,
    required String buttonLabel,
    required VoidCallback onPressed,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Icon(icon, size: 58, color: AppColors.accent),
      const SizedBox(height: 16),
      Text(
        title,
        textAlign: TextAlign.center,
        style: AppTextStyles.heading1.copyWith(color: AppColors.text),
      ),
      const SizedBox(height: 10),
      Text(
        body,
        textAlign: TextAlign.center,
        style: AppTextStyles.bodySmall.copyWith(height: 1.5),
      ),
      const SizedBox(height: 26),
      ElevatedButton(onPressed: onPressed, child: Text(buttonLabel)),
    ],
  );

  Widget _orderStep(IconData icon, String title, String body) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: AppColors.accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: AppColors.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(body, style: AppTextStyles.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}
