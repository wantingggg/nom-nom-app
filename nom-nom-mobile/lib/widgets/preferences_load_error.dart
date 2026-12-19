import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'nom_nom_empty_state.dart';
import 'nom_nom_mascot.dart';

/// Replaces a preferences form whose saved values could not be loaded, so
/// blanks or defaults cannot be saved over them.
class PreferencesLoadError extends StatelessWidget {
  const PreferencesLoadError({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.background,
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              style: IconButton.styleFrom(foregroundColor: AppTheme.brown),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const NomNomEmptyState(
                        mascot: NomNomThinkingMascot(size: 92),
                        title: 'Could not load your preferences',
                        message:
                            'Your saved preferences have not been changed. '
                            'Check your connection and try again.',
                      ),
                      TextButton(
                        onPressed: onRetry,
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.brown,
                          textStyle: AppTheme.secondaryButtonLabel,
                        ),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
