import 'package:flutter/material.dart';

/// Fills the available height, so a Column child can use Spacers, and scrolls
/// only when the child does not fit: a small screen, large text, landscape or
/// an open keyboard.
///
/// Not for pages with text fields: Flutter underestimates their height here.
class ScrollWhenNeeded extends StatelessWidget {
  const ScrollWhenNeeded({
    super.key,
    required this.padding,
    required this.child,
  });

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    // Otherwise iOS lets a page that fits be dragged.
    primary: false,
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(padding: padding, child: child),
      ),
    ],
  );
}
