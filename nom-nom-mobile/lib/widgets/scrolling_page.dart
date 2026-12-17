import 'package:flutter/material.dart';

/// A page that scrolls as one, like the Bite Directory list: [header] moves
/// away with the content instead of staying fixed above it.
///
/// Place it inside a SafeArea so that nothing scrolls under the status bar.
class ScrollingPage extends StatelessWidget {
  const ScrollingPage({super.key, required this.header, required this.sliver});

  final Widget header;

  /// The content, such as [SliverPaddedList] or [SliverCentered]. Builders
  /// between the page and these must return slivers too.
  final Widget sliver;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverToBoxAdapter(child: header),
      sliver,
    ],
  );
}

/// A message or loading indicator, centred in the space below the header.
class SliverCentered extends StatelessWidget {
  const SliverCentered({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SliverFillRemaining(hasScrollBody: false, child: Center(child: child));
}

class SliverPaddedList extends StatelessWidget {
  const SliverPaddedList({
    super.key,
    required this.padding,
    required this.children,
  });

  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: padding,
    sliver: SliverList.list(children: children),
  );
}
