/// Identity-only customer record written before delivery onboarding.
/// Address and landmark are intentionally added by CustomerOnboardingScreen.
Map<String, dynamic> initialCustomerRecord({
  required String uid,
  required String fullName,
  required String firstName,
  required String lastName,
  required String email,
  required String contact,
  required Object createdAt,
  Object? termsAcceptedAt,
}) => {
  'uid': uid,
  'fullName': fullName,
  'firstName': firstName,
  'lastName': lastName,
  'email': email,
  'contact': contact,
  'type': 'New',
  'points': 0,
  'onboardingComplete': false,
  'createdAt': createdAt,
  if (termsAcceptedAt != null) ...{
    'termsAcceptedAt': termsAcceptedAt,
    'termsVersion': '1.0',
  },
};
