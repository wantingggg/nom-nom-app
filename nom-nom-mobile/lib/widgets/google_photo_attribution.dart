import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/restaurant.dart';
import '../theme/app_theme.dart';

Uri? safePhotoSourceUri(String? value) {
  final uri = Uri.tryParse(value ?? '');
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (host != 'google.com' &&
      !host.endsWith('.google.com') &&
      host != 'maps.app.goo.gl') {
    return null;
  }
  return uri;
}

class GooglePhotoSourceLink extends StatelessWidget {
  const GooglePhotoSourceLink({super.key, required this.source});
  final String? source;
  @override
  Widget build(BuildContext context) {
    final uri = safePhotoSourceUri(source);
    if (uri == null) return const SizedBox.shrink();
    return InkWell(
      onTap: () => launchUrl(uri, mode: LaunchMode.externalApplication),
      child: const Text(
        'View photo on Google Maps',
        style: TextStyle(fontSize: 8, decoration: TextDecoration.underline),
      ),
    );
  }
}

class GoogleMapsAttribution extends StatelessWidget {
  const GoogleMapsAttribution({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 5),
    child: Image.asset(
      'assets/images/GoogleMaps_Logo_DarkGray_2x.png',
      height: 12,
      semanticLabel: 'Google Maps',
    ),
  );
}

class GooglePhotoAttributionLabel extends StatelessWidget {
  const GooglePhotoAttributionLabel({
    required this.attributions,
    this.textColor = AppTheme.mutedText,
    super.key,
  });

  final List<RestaurantPhotoAttribution> attributions;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final authors = attributions.where(
      (value) => value.displayName.trim().isNotEmpty,
    );
    if (authors.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('google-photo-attribution'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        spacing: 2,
        children: authors.map((author) {
          final uri = Uri.tryParse(author.uri ?? '');
          final safe =
              uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
          return InkWell(
            onTap: safe
                ? () => launchUrl(uri, mode: LaunchMode.externalApplication)
                : null,
            child: Text(
              'Photo by ${author.displayName}',
              style: TextStyle(
                fontFamily: AppTheme.bodyFont,
                fontSize: 8,
                color: textColor,
                decoration: safe ? TextDecoration.underline : null,
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
