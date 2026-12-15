import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// A 44 px round icon button in the AI Guide header style: white, pale
/// yellow border, brown icon.
class NomNomCircleButton extends StatelessWidget {
  const NomNomCircleButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFF4D998))),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            icon,
            size: 21,
            color: onTap == null ? const Color(0xFFC7B8AE) : AppTheme.brown,
          ),
        ),
      ),
    ),
  );
}

/// The header of a full-screen secondary page (Chat History, Notifications):
/// a round back button, then the page heading and a one-line description.
class NomNomPageHeader extends StatelessWidget {
  const NomNomPageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.onBack,
  });

  final String title;
  final String subtitle;

  /// Defaults to closing the page.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NomNomCircleButton(
          tooltip: 'Back',
          icon: Icons.arrow_back_rounded,
          onTap: onBack ?? () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          style: AppTheme.brandName.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w400,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          subtitle,
          style: const TextStyle(
            fontFamily: AppTheme.poppinsFont,
            fontSize: 12,
            color: AppTheme.mutedText,
          ),
        ),
      ],
    ),
  );
}
