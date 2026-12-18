import 'package:flutter/material.dart';

/// Closes the keyboard when an empty part of [child] is tapped. The text typed
/// so far stays in its field.
///
/// It only gets taps that nothing inside [child] wants, so buttons, cards and
/// other fields still respond to the first tap. Use it on pages with text
/// fields, but never around a map: it would delay the map's own gestures.
class KeyboardDismissArea extends StatelessWidget {
  const KeyboardDismissArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    // Otherwise VoiceOver would announce the whole page as tappable.
    excludeFromSemantics: true,
    onTap: dismissKeyboard,
    child: child,
  );
}

/// A page's [SafeArea] that is also a [KeyboardDismissArea], including the
/// space around the notch and home indicator.
class KeyboardDismissSafeArea extends StatelessWidget {
  const KeyboardDismissSafeArea({
    super.key,
    this.bottom = true,
    required this.child,
  });

  final bool bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) => KeyboardDismissArea(
    child: SafeArea(bottom: bottom, child: child),
  );
}

/// Takes focus from the text field being edited, if any. Focus on anything
/// else, such as a button reached with the Tab key, is left alone.
void dismissKeyboard() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus?.context?.findAncestorStateOfType<EditableTextState>() != null) {
    focus!.unfocus();
  }
}
