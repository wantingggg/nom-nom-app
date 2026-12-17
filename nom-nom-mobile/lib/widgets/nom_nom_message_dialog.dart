import 'package:flutter/material.dart';

import 'nom_nom_confirmation_dialog.dart';

/// Shows a message with a single brown button, in the shared dialog style.
Future<void> showNomNomMessageDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String buttonLabel,
}) => showNomNomDialog<void>(
  context,
  builder: (dialogContext) => NomNomConfirmationDialog(
    title: title,
    description: message,
    confirmLabel: buttonLabel,
    showCancel: false,
    onConfirm: () => Navigator.of(dialogContext).pop(),
  ),
);
