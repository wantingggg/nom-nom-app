import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Placeholder shown when a restaurant photo is not available.
class RestaurantPhotoFallback extends StatelessWidget {
  const RestaurantPhotoFallback({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFFFFF3D6),
    child: Center(
      child: Icon(Icons.restaurant_rounded, size: 42, color: AppTheme.brown),
    ),
  );
}
