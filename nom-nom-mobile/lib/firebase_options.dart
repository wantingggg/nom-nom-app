import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      case TargetPlatform.macOS:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for macos - '
          'you can reconfigure this by running the FlutterFire CLI again.',
        );
      case TargetPlatform.windows:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for windows - '
          'you can reconfigure this by running the FlutterFire CLI again.',
        );
      case TargetPlatform.linux:
        throw UnsupportedError(
          'DefaultFirebaseOptions have not been configured for linux - '
          'you can reconfigure this by running the FlutterFire CLI again.',
        );
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDf1ZoQ8ZuppkNdhXkl4Z-P3rD93u9etg4',
    appId: '1:34100791186:android:9360bfe1ff14070d10a34b',
    messagingSenderId: '34100791186',
    projectId: 'nom-nom-cp2',
    storageBucket: 'nom-nom-cp2.firebasestorage.app',
  );
  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCOERSdxQd5iIfRcCFgcXxMfIi098gadK0',
    appId: '1:34100791186:ios:0639b2be7deaa0ee10a34b',
    messagingSenderId: '34100791186',
    projectId: 'nom-nom-cp2',
    storageBucket: 'nom-nom-cp2.firebasestorage.app',
    iosBundleId: 'com.example.nomNomMobile',
  );
  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyB6e_ihIIedWaOKjH5w8YYv8Tqyb-08JLs',
    appId: '1:34100791186:web:13a1db5fb12df3b410a34b',
    messagingSenderId: '34100791186',
    projectId: 'nom-nom-cp2',
    authDomain: 'nom-nom-cp2.firebaseapp.com',
    storageBucket: 'nom-nom-cp2.firebasestorage.app',
    measurementId: 'G-L22S0FRRVK',
  );
}