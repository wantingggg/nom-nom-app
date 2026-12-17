import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The header of a secondary page, as on Food Preferences: a brown back
/// arrow, a serif title and an optional one-line description.
class NomNomPageHeader extends StatelessWidget {
  /// For settings and form pages that already have their own page padding.
  const NomNomPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
  }) : _titleGap = 32,
       _padding = EdgeInsets.zero;

  /// For pages showing a list below a fixed header: closer together, with the
  /// page padding included.
  const NomNomPageHeader.list({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
  }) : _titleGap = 16,
       _padding = const EdgeInsets.fromLTRB(24, 8, 24, 0);

  final String title;
  final String? subtitle;

  /// Defaults to closing the page.
  final VoidCallback? onBack;
  final double _titleGap;
  final EdgeInsets _padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconButton(
          tooltip: 'Back',
          onPressed: onBack ?? () => Navigator.of(context).maybePop(),
          style: IconButton.styleFrom(
            foregroundColor: AppTheme.brown,
            // Desktop browsers would otherwise shrink it below 48 px.
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        SizedBox(height: _titleGap),
        Semantics(
          header: true,
          child: Text(
            title,
            style: AppTheme.brandName.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        if (subtitle case final subtitle?) ...[
          const SizedBox(height: 8),
          Text(subtitle, style: AppTheme.splashDescription),
        ],
      ],
    ),
  );
}
