import 'invite_sharing.dart';

/// Not on the web: share_plus is used instead.
bool isSupported() => false;

Future<ShareSheetResult> share(String text) async =>
    ShareSheetResult.unsupported;
