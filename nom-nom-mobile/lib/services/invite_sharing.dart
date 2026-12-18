import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'web_share_stub.dart'
    if (dart.library.js_interop) 'web_share_web.dart'
    as web_share;

/// The invitation to a dining group. Only the code changes.
String groupInviteMessage(String code) =>
    '🍚 Let’s dine together!\n\n'
    'Join my dining group on Nom Nom and find our next favourite restaurant '
    'together.\n\n'
    'Group Code: $code\n\n'
    'Open Nom Nom, go to Group Dining and enter the group code to join!';

/// A code is shared only when it is a complete six-digit code.
bool isShareableGroupCode(Object? code) =>
    code is String && RegExp(r'^[0-9]{6}$').hasMatch(code);

/// What a share sheet reported.
enum ShareSheetResult { shared, dismissed, unsupported }

/// What happened when the user shared or copied.
enum InviteOutcome {
  /// The share sheet was used, or closed without sharing. Nothing else
  /// happens, and nothing is copied.
  shared,
  dismissed,

  /// Sharing is not available or failed, so the invitation was copied.
  copiedInvitation,
  copiedCode,

  /// Copying failed too.
  failed,
}

typedef ShareText =
    Future<ShareSheetResult> Function(String text, Rect? origin);
typedef CopyText = Future<void> Function(String text);

/// Shares or copies group invitations. Nothing here reads or changes the group.
class InviteSharing {
  InviteSharing({ShareText? share, CopyText? copy, bool? canShare})
    : _share = share ?? (kIsWeb ? _webShare : _nativeShare),
      _copy = copy ?? _clipboard,
      canShare = canShare ?? (!kIsWeb || web_share.isSupported());

  final ShareText _share;
  final CopyText _copy;

  /// False on browsers without the Web Share API, where the button copies
  /// the invitation instead.
  final bool canShare;

  static Future<void> _clipboard(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  static Future<ShareSheetResult> _nativeShare(
    String text,
    Rect? origin,
  ) async {
    final result = await SharePlus.instance.share(
      // The origin places the popover on iPad; without it the sheet can fail.
      ShareParams(text: text, sharePositionOrigin: origin),
    );
    return switch (result.status) {
      ShareResultStatus.dismissed => ShareSheetResult.dismissed,
      // `unavailable` means the platform cannot report the result, not that
      // the sheet failed to open.
      _ => ShareSheetResult.shared,
    };
  }

  /// share_plus would open an email draft when the browser cannot share, so
  /// the Web Share API is used directly.
  static Future<ShareSheetResult> _webShare(String text, Rect? origin) =>
      web_share.share(text);

  Future<InviteOutcome> copyCode(String code) async {
    try {
      await _copy(code);
      return InviteOutcome.copiedCode;
    } catch (_) {
      return InviteOutcome.failed;
    }
  }

  Future<InviteOutcome> shareInvite(String code, {Rect? origin}) async {
    final message = groupInviteMessage(code);
    if (canShare) {
      try {
        switch (await _share(message, origin)) {
          case ShareSheetResult.shared:
            return InviteOutcome.shared;
          case ShareSheetResult.dismissed:
            return InviteOutcome.dismissed;
          case ShareSheetResult.unsupported:
            break;
        }
      } catch (_) {
        // Fall back to copying below.
      }
    }
    try {
      await _copy(message);
      return InviteOutcome.copiedInvitation;
    } catch (_) {
      return InviteOutcome.failed;
    }
  }
}
