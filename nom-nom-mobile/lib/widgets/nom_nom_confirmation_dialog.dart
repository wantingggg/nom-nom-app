import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Opens [builder]'s dialog over the shared dimmed background.
Future<T?> showNomNomDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) => showDialog<T>(
  context: context,
  barrierColor: Colors.black54,
  builder: builder,
);

/// Asks for confirmation. Cancel, Back and tapping outside all return false.
Future<bool> showNomNomConfirmationDialog(
  BuildContext context, {
  required String title,
  String? description,
  Widget? content,
  required String confirmLabel,
  bool destructive = false,
}) async =>
    await showNomNomDialog<bool>(
      context,
      builder: (dialogContext) => NomNomConfirmationDialog(
        title: title,
        description: description,
        content: content,
        confirmLabel: confirmLabel,
        destructive: destructive,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
      ),
    ) ??
    false;

/// The app's dialog: a serif title, a description, optional [content] and
/// filled buttons. Cancel closes it without a result.
class NomNomConfirmationDialog extends StatelessWidget {
  const NomNomConfirmationDialog({
    super.key,
    required this.title,
    this.description,
    this.content,
    required this.confirmLabel,
    required this.onConfirm,
    this.destructive = false,
    this.showCancel = true,
  });

  final String title;
  final String? description;
  final Widget? content;
  final String confirmLabel;
  final VoidCallback onConfirm;
  final bool destructive;

  /// False for a message with a single button.
  final bool showCancel;

  static const destructiveRed = Color(0xFFA63D32);
  static const descriptionStyle = TextStyle(
    fontFamily: AppTheme.poppinsFont,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.5,
    color: AppTheme.mutedText,
  );

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
    constraints: const BoxConstraints(minWidth: 280, maxWidth: 400),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    // Scrolls only when large text or the keyboard makes it too tall.
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            namesRoute: true,
            header: true,
            child: Text(
              title,
              style: const TextStyle(
                fontFamily: AppTheme.displayFont,
                fontSize: 25,
                fontWeight: FontWeight.w400,
                color: AppTheme.darkText,
              ),
            ),
          ),
          if (description case final description?) ...[
            const SizedBox(height: 16),
            Text(description, style: descriptionStyle),
          ],
          if (content case final content?) ...[
            const SizedBox(height: 16),
            content,
          ],
          const SizedBox(height: 24),
          _DialogButtons(
            confirmLabel: confirmLabel,
            onConfirm: onConfirm,
            destructive: destructive,
            showCancel: showCancel,
          ),
        ],
      ),
    ),
  );
}

/// Side by side when both labels fit on one line, otherwise stacked at full
/// width, so a long label or large text is never shrunk or cut off.
class _DialogButtons extends StatelessWidget {
  const _DialogButtons({
    required this.confirmLabel,
    required this.onConfirm,
    required this.destructive,
    required this.showCancel,
  });

  final String confirmLabel;
  final VoidCallback onConfirm;
  final bool destructive;
  final bool showCancel;

  static const _gap = 10.0;
  static const _sidePadding = 8.0;
  static const _cancelLabel = 'Cancel';
  static final _labelStyle = AppTheme.primaryButtonLabel.copyWith(fontSize: 13);

  /// [tint] is laid over the background on hover and press; keyboard focus
  /// adds an outline just outside the button.
  static ButtonStyle _style({
    required Color background,
    required Color foreground,
    required Color tint,
  }) => ButtonStyle(
    backgroundColor: WidgetStatePropertyAll(background),
    foregroundColor: WidgetStatePropertyAll(foreground),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed)) {
        return tint.withValues(alpha: 0.16);
      }
      if (states.contains(WidgetState.hovered)) {
        return tint.withValues(alpha: 0.08);
      }
      return Colors.transparent;
    }),
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(
              color: AppTheme.darkText,
              width: 2,
              strokeAlign: BorderSide.strokeAlignOutside,
            )
          : BorderSide.none,
    ),
    elevation: const WidgetStatePropertyAll(0),
    textStyle: WidgetStatePropertyAll(_labelStyle),
    minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: _sidePadding, vertical: 12),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    visualDensity: VisualDensity.standard,
  );

  double _widthOf(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: DefaultTextStyle.of(context).style.merge(_labelStyle),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final confirmWidth = _widthOf(context, confirmLabel);
      final fitsFullWidth =
          confirmWidth <= constraints.maxWidth - _sidePadding * 2;
      final confirm = FilledButton(
        onPressed: onConfirm,
        style: _style(
          background: destructive
              ? NomNomConfirmationDialog.destructiveRed
              : AppTheme.brown,
          foreground: Colors.white,
          tint: Colors.white,
        ),
        child: Text(
          confirmLabel,
          maxLines: fitsFullWidth ? 1 : null,
          textAlign: TextAlign.center,
        ),
      );
      if (!showCancel) return SizedBox(width: double.infinity, child: confirm);

      final cancel = TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: _style(
          background: const Color(0xFFF3F0EB),
          foreground: AppTheme.darkText,
          tint: AppTheme.brown,
        ),
        child: const Text(_cancelLabel, maxLines: 1),
      );
      final room = (constraints.maxWidth - _gap) / 2 - _sidePadding * 2;
      if (confirmWidth <= room && _widthOf(context, _cancelLabel) <= room) {
        return Row(
          children: [
            Expanded(child: cancel),
            const SizedBox(width: _gap),
            Expanded(child: confirm),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          confirm,
          const SizedBox(height: _gap),
          cancel,
        ],
      );
    },
  );
}
