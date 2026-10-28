// ignore_for_file: avoid_classes_with_only_static_members
class LegalText {
  static const String termsVersion  = '1.0';
  static const String _ownerContact = '[OWNER CONTACT]';
  static const String _effectiveDate = '[EFFECTIVE DATE]';

  static const String terms = '''
TERMS AND CONDITIONS
Edelycalie Water Refilling Station
Effective: $_effectiveDate

1. SERVICE DESCRIPTION
Edelycalie Water Refilling Station ("we", "the station") provides purified drinking water refilling, delivery, and pick-up services through the AquaLink PH app. By creating an account and placing orders, you agree to these Terms and Conditions.

2. ACCOUNT RESPONSIBILITIES
You are responsible for keeping your login credentials confidential. You must provide accurate information (name, address, contact number) when registering. Notify us immediately if you suspect unauthorised use of your account.

3. ORDERING & CANCELLATION
Orders may be placed through the app for delivery or pick-up. Online orders are limited to a maximum of 10 gallons per order; for orders of 11 gallons or more, please contact the station directly. Once an order is confirmed by staff, cancellation requests must be communicated directly to the station. We reserve the right to cancel orders due to stock unavailability or delivery constraints.

4. PAYMENT
Accepted payment methods are Cash and GCash. GCash payments must include a valid reference number, which our staff will verify before releasing the order. Payment is due upon delivery or pick-up unless otherwise agreed.

5. DELIVERY AREA & SCHEDULE
Delivery is available within our designated service area. Delivery schedules are subject to available slots and rider availability. We will notify you of any delays.

6. GALLON OWNERSHIP & QR-TAGGED GALLONS
Gallons provided by the station remain the property of Edelycalie Water Refilling Station unless sold outright. QR-tagged gallon containers are registered under your account. You are responsible for the safekeeping of registered gallons. Report lost or damaged gallons to the station immediately.

7. PROHIBITED USE
You may not use the platform for fraudulent orders, misrepresentation, or any activity that disrupts the station's operations. Abuse of the rewards system is prohibited.

8. CHANGES TO TERMS
We may update these Terms and Conditions at any time. Continued use of the app after changes constitutes acceptance of the revised terms.

9. CONTACT
For questions about these terms, contact us at $_ownerContact.
''';

  static const String privacy = '''
PRIVACY NOTICE
Edelycalie Water Refilling Station
Effective: $_effectiveDate
Pursuant to Republic Act No. 10173 (Data Privacy Act of 2012)

1. WHAT WE COLLECT
We collect the following personal information:
• Full name (first name and last name)
• Contact number
• Email address
• Delivery address and optional landmark
• Order history and transaction records
• Device location (latitude, longitude, accuracy in metres) when you tap "Use my current location". This is stored in your account and shared only with delivery staff.

2. WHY WE COLLECT IT
Your information is used for:
• Processing and fulfilling your orders
• Coordinating delivery and pick-up
• Verifying GCash payments via reference number
• Sending order status notifications
• Generating anonymised analytics to improve our services

3. WHO CAN ACCESS YOUR DATA
Your personal information is accessible only to authorised station administrators and staff. We do not sell, share, or disclose your data to third parties except as required by law.

4. DATA STORAGE
All data is stored securely on Google Firebase (Cloud Firestore), which complies with international data security standards. Firebase servers are operated by Google LLC.

5. RETENTION
We retain your personal data for as long as your account is active and for a reasonable period thereafter to comply with legal obligations and resolve disputes.

6. YOUR RIGHTS
Under RA 10173, you have the right to:
• Access: Request a copy of your personal data held by us.
• Correction: Request correction of inaccurate or incomplete data.
• Deletion: Request deletion of your account and associated data, subject to legal retention requirements.
• Portability: Request a copy of your data in a structured, commonly used format.
To exercise these rights, contact us at $_ownerContact.

7. CONTACT FOR PRIVACY CONCERNS
Our designated Privacy Contact can be reached at $_ownerContact.
''';
}
