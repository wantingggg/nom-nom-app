import 'package:flutter/material.dart';

/// A page that scrolls as one, like the Bite Directory list: [header] moves
/// away with the content instead of staying fixed above it.
///
/// Place it inside a SafeArea so that nothing scrolls under the status bar.
class ScrollingPage extends StatelessWidget {
  const ScrollingPage({
    super.key,
    required this.header,
    required this.sliver,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
  });

  final Widget header;

  /// The content, such as [SliverPaddedList] or [SliverCentered]. Builders
  /// between the page and these must return slivers too.
  final Widget sliver;

  /// Pages with text fields close the keyboard when dragged.
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    keyboardDismissBehavior: keyboardDismissBehavior,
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
  Widget build(BuildContext context) => SliverFillRemaining(
    hasScrollBody: false,
    // Keeps a message centred when it wraps.
    child: DefaultTextStyle.merge(
      textAlign: TextAlign.center,
      child: Center(child: child),
    ),
  );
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
