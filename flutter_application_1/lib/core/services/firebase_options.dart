import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android: return android;
      default: return web;
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
    authDomain: 'aqualink-ph.firebaseapp.com',
    projectId: 'aqualink-ph',
    storageBucket: 'aqualink-ph.firebasestorage.app',
    messagingSenderId: '128246091405',
    appId: '1:128246091405:web:30ce802a12500c807edcc4',
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyAWp-t0KQsTN8uymRm_iiaADnFuOPuTaI0',
    authDomain: 'aqualink-ph.firebaseapp.com',
    projectId: 'aqualink-ph',
    storageBucket: 'aqualink-ph.firebasestorage.app',
    messagingSenderId: '128246091405',
    appId: '1:128246091405:web:30ce802a12500c807edcc4',
  );
}
