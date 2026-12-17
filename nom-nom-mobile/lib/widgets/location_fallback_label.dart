import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shown in place of the location label while Home and Bite Directory search
/// from Bandar Sunway only because no valid location is available.
class LocationFallbackLabel extends StatelessWidget {
  const LocationFallbackLabel({
    super.key,
    required this.pin,
    required this.onChooseArea,
    this.singleLine = false,
  });

  final Widget pin;
  final VoidCallback? onChooseArea;

  /// For the fixed-height map header: shrinks long lines instead of wrapping.
  final bool singleLine;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontFamily: AppTheme.poppinsFont,
      fontSize: 12,
      color: AppTheme.mutedText,
    );
    Widget line(Widget text) => singleLine
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: text,
          )
        : text;

    return Semantics(
      button: true,
      child: InkWell(
        key: const Key('location-fallback'),
        onTap: onChooseArea,
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.pressed) ||
                  states.contains(WidgetState.focused)
              ? AppTheme.brown.withValues(alpha: 0.12)
              : Colors.transparent,
        ),
        borderRadius: BorderRadius.circular(8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            pin,
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  line(
                    const Text(
                      'Bandar Sunway (default search area)',
                      style: style,
                    ),
                  ),
                  line(
                    Text.rich(
                      const TextSpan(
                        text: 'Location unavailable · ',
                        children: [
                          TextSpan(
                            text: 'Choose area',
                            style: TextStyle(
                              color: AppTheme.brown,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      style: style.copyWith(fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
