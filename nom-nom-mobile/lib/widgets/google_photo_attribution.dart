import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/restaurant.dart';
import '../theme/app_theme.dart';

class GooglePhotoAttributionLabel extends StatelessWidget {
  const GooglePhotoAttributionLabel({
    required this.attributions,
    this.textColor = AppTheme.mutedText,
    super.key,
  });

  final List<RestaurantPhotoAttribution> attributions;
  final Color textColor;

  Uri? get _safeUri {
    for (final attribution in attributions) {
      final uri = Uri.tryParse(attribution.uri ?? '');
      if (uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty) {
        return uri;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final names = attributions
        .map((value) => value.displayName.trim())
        .where((value) => value.isNotEmpty)
        .join(', ');
    if (names.isEmpty) return const SizedBox.shrink();
    final uri = _safeUri;
    final label = Padding(
      key: const ValueKey('google-photo-attribution'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text(
        'Photo by $names',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: AppTheme.bodyFont,
          fontSize: 8,
          color: textColor,
          decoration: uri == null ? null : TextDecoration.underline,
          decorationColor: textColor,
        ),
      ),
    );
    if (uri == null) return label;
    return Semantics(
      link: true,
      label: 'Open photo credit for $names',
      child: InkWell(
        onTap: () => launchUrl(uri, mode: LaunchMode.externalApplication),
        child: label,
      ),
    );
  }
}
