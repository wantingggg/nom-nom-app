import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/restaurant.dart';
import '../theme/app_theme.dart';

class GooglePhotoAttributionLabel extends StatelessWidget {
  const GooglePhotoAttributionLabel({required this.attributions, super.key});

  final List<RestaurantPhotoAttribution> attributions;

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
    final label = Container(
      key: const ValueKey('google-photo-attribution'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'Photo: $names',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: AppTheme.bodyFont,
          fontSize: 9,
          color: Colors.white,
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
