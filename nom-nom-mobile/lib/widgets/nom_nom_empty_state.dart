import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// An empty state in the Favourite Restaurants style: a 92 px mascot, 16 px
/// gap, a bold title and a short description.
class NomNomEmptyState extends StatelessWidget {
  const NomNomEmptyState({
    super.key,
    required this.mascot,
    required this.title,
    required this.message,
  });

  /// The mascot widget, already sized (92 px).
  final Widget mascot;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        mascot,
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppTheme.darkText,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 12,
            height: 1.5,
            color: AppTheme.mutedText,
          ),
        ),
      ],
    ),
  );
}
