import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class InactivityWarningDialog extends StatelessWidget {
  const InactivityWarningDialog({
    super.key,
    required this.seconds,
    required this.onSignOut,
    required this.onStaySignedIn,
    required this.backgroundColor,
    required this.secondaryTextColor,
  });

  final ValueListenable<int> seconds;
  final FutureOr<void> Function() onSignOut;
  final FutureOr<void> Function() onStaySignedIn;
  final Color backgroundColor;
  final Color secondaryTextColor;

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: backgroundColor,
    title: const Text(
      'Stay signed in?',
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    ),
    content: ValueListenableBuilder<int>(
      valueListenable: seconds,
      builder: (_, value, _) => Text(
        'You have been inactive for a while. '
        'You will be signed out in $value seconds.',
        style: TextStyle(fontSize: 13, color: secondaryTextColor),
      ),
    ),
    actions: [
      TextButton(
        key: const Key('inactivity-sign-out'),
        onPressed: () => onSignOut(),
        child: const Text('Sign out'),
      ),
      ElevatedButton(
        key: const Key('inactivity-stay-signed-in'),
        onPressed: () => onStaySignedIn(),
        child: const Text('Stay signed in'),
      ),
    ],
  );
}
