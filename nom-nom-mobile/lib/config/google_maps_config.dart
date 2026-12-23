import 'package:flutter/foundation.dart';

class GoogleMapsConfig {
  GoogleMapsConfig._();

  static const _iosMapId = '13d03223cea66f65d6d48217';
  static const _webMapId = '13d03223cea66f65dc0741ae';

  static String? get activeMapId {
    if (kIsWeb) {
      return _isConfigured(_webMapId) ? _webMapId : null;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return _isConfigured(_iosMapId) ? _iosMapId : null;
    }

    return null;
  }

  static bool _isConfigured(String mapId) => !mapId.startsWith('PASTE_YOUR_');
}
