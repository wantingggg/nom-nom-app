import 'package:flutter/material.dart';

import '../../services/invite_sharing.dart';
import '../../theme/app_theme.dart';

/// The dining group code with a copy button and Share Invite. Shown only in
/// the room of the group, to its members.
class GroupCodeCard extends StatefulWidget {
  const GroupCodeCard({super.key, required this.code, this.sharing});

  final String code;

  /// Defaults to the platform's share sheet and clipboard.
  final InviteSharing? sharing;

  @override
  State<GroupCodeCard> createState() => _GroupCodeCardState();
}

class _GroupCodeCardState extends State<GroupCodeCard> {
  late final InviteSharing _sharing = widget.sharing ?? InviteSharing();
  bool _busy = false;

  bool get _shareable => isShareableGroupCode(widget.code);

  void _tell(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyCode() async {
    final outcome = await _sharing.copyCode(widget.code);
    _tell(
      outcome == InviteOutcome.copiedCode
          ? 'Code copied'
          : 'The code couldn’t be copied. Please try again.',
    );
  }

  Future<void> _share(BuildContext buttonContext) async {
    if (_busy) return;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    setState(() => _busy = true);
    try {
      final outcome = await _sharing.shareInvite(widget.code, origin: origin);
      switch (outcome) {
        case InviteOutcome.shared:
        case InviteOutcome.dismissed:
        case InviteOutcome.copiedCode:
          break;
        case InviteOutcome.copiedInvitation:
          _tell(
            _sharing.canShare
                ? 'Sharing isn’t available, so the invitation was copied.'
                : 'Invitation copied',
          );
        case InviteOutcome.failed:
          _tell(
            'The invitation couldn’t be shared or copied. Please try again.',
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _sharing.canShare ? 'Share Invite' : 'Copy Invitation';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFAE8),
        border: Border.all(color: const Color(0xFFFFD66B)),
        borderRadius: BorderRadius.circular(8),
      ),
      // Side by side when both fit; otherwise the button moves below.
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.start,
        spacing: 12,
        overflowSpacing: 8,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'DINING GROUP CODE',
                style: TextStyle(
                  fontFamily: AppTheme.poppinsFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.brown,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Flexible lets an unexpected long code wrap, as before.
                  Flexible(
                    child: SelectableText(
                      widget.code,
                      style: const TextStyle(
                        fontFamily: AppTheme.poppinsFont,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.darkText,
                      ),
                    ),
                  ),
                  if (_shareable)
                    IconButton(
                      tooltip: 'Copy group code',
                      onPressed: _copyCode,
                      // Apple's minimum touch target.
                      constraints: const BoxConstraints.tightFor(
                        width: 44,
                        height: 44,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.copy_rounded,
                        size: 18,
                        color: AppTheme.brown,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (_shareable)
            Builder(
              builder: (buttonContext) => Semantics(
                button: true,
                label: _sharing.canShare
                    ? 'Share group invitation'
                    : 'Copy group invitation',
                excludeSemantics: true,
                onTap: _busy ? null : () => _share(buttonContext),
                child: SizedBox(
                  height: 44,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.brown,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AppTheme.brown.withValues(
                        alpha: 0.6,
                      ),
                      disabledForegroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: _busy ? null : () => _share(buttonContext),
                    icon: Icon(
                      _sharing.canShare
                          ? Icons.ios_share_rounded
                          : Icons.copy_rounded,
                      size: 17,
                    ),
                    label: Text(
                      label,
                      style: AppTheme.primaryButtonLabel.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
