import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/auth_service.dart';
import 'package:flutter_application_1/core/utils/delivery_address.dart';
import 'package:flutter_application_1/core/utils/errors.dart';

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
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadSavedDeliveryDetails();
  }

  @override
  void dispose() {
    _addressController.dispose();
    _landmarkController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedDeliveryDetails() async {
    final user = AuthService.currentUser;
    if (user == null) return;
    try {
      final data =
          (await FirebaseFirestore.instance
                  .collection('customers')
                  .doc(user.uid)
                  .get())
              .data() ??
          {};
      if (!mounted) return;
      _addressController.text = (data['address'] as String?) ?? '';
      _landmarkController.text = (data['landmark'] as String?) ?? '';
    } catch (_) {
      // The form remains usable if the optional prefill cannot be loaded.
    }
  }

  Future<void> _saveAddress() async {
    final address = _addressController.text.trim();
    final addressError = DeliveryAddress.validateAddress(address);
    if (addressError != null) {
      setState(() => _error = addressError);
      return;
    }
    final landmark = _landmarkController.text.trim();
    final landmarkError = DeliveryAddress.validateLandmark(landmark);
    if (landmarkError != null) {
      setState(() => _error = landmarkError);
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
            'landmark': landmark,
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
        'Enter your house or unit number, street, barangay, and city.',
        textAlign: TextAlign.center,
        style: AppTextStyles.bodySmall,
      ),
      const SizedBox(height: 22),
      TextField(
        controller: _addressController,
        maxLength: DeliveryAddress.maxAddressLength,
        maxLines: 2,
        decoration: const InputDecoration(
          labelText: 'Complete Delivery Address',
          hintText: 'House or unit number, street, barangay, and city',
          prefixIcon: Icon(Icons.home_outlined),
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _landmarkController,
        maxLength: DeliveryAddress.maxLandmarkLength,
        maxLines: 2,
        decoration: const InputDecoration(
          labelText: 'Landmark / Directions (optional)',
          hintText:
              'Example: Katabi ng green na gate, tapat ng sari-sari store.',
          prefixIcon: Icon(Icons.place_outlined),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        'Add a nearby landmark or instructions to help our delivery staff find your house.',
        style: AppTextStyles.bodySmall,
      ),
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
