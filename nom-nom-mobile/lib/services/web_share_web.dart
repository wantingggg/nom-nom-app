import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'invite_sharing.dart';

bool isSupported() {
  final navigator = web.window.navigator as JSObject;
  return navigator.has('share') &&
      (!navigator.has('canShare') ||
          web.window.navigator.canShare(web.ShareData(text: 'Nom Nom')));
}

Future<ShareSheetResult> share(String text) async {
  if (!isSupported()) return ShareSheetResult.unsupported;
  try {
    await web.window.navigator.share(web.ShareData(text: text)).toDart;
    return ShareSheetResult.shared;
  } catch (error) {
    // Closing the share sheet rejects with a DOMException named AbortError.
    // Its text is the same with either web compiler.
    if ('$error'.contains('AbortError')) return ShareSheetResult.dismissed;
    rethrow;
  }
}
